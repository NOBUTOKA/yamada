# Instructions for Coding Agents

These instructions govern the development of omal. Project coding conventions do not apply to the MATLAB source that omal reads.

## Project Invariants

- Never execute the source being read. Do not call `eval`, `feval`, or any other evaluating function on it, and do not build a syntax tree.
- Read source as every supported MATLAB release does. When MATLAB's behavior is uncertain, verify it against MATLAB instead of guessing.
- Read literals conservatively. Reject any text that would need evaluation rather than approximating its value.
- Leave the results for source with a syntax error unspecified; do not add recovery that guesses at its meaning.
- Consult `doc/ARCHITECTURE.md` when changing architectural boundaries, statement splitting, tokenization, block tracking, or literal reading.

## Source Conventions

These conventions apply to project-owned source code.

### Formatting and Documentation

- MATLAB source and test `.m` files must use UTF-8 without a BOM and CRLF line endings.
- Write MATLAB comments and documentation in English.
- Document every function and method, including test methods and local helpers, immediately after its declaration.
- Provide class help immediately after `classdef`, describing the class's purpose and responsibilities, with a usage example when useful.
- Start class and method H1 lines with the exact declared name and capitalization.
- Document every publicly readable property immediately before its declaration, using its declared name as the H1 name.
- Add a concise comment before each meaningful group of operations, such as validation, model mutation, traversal, generation, I/O, and cleanup.
- Explain non-obvious intent and implementation constraints without commenting self-evident code.

### MATLAB Types and Interfaces

- Add `arguments (Input)` and `arguments (Output)` blocks to every function and method you add or modify. Omit empty blocks. Do not use them in nested functions or `methods (Test)` methods, where MATLAB forbids them, or in handle-class `delete` methods, where validation prevents MATLAB from recognizing the destructor.
- Prefer `string` and double-quoted literals. Use `char` or character-vector cell arrays only at compatibility boundaries.
- Use typed object arrays for homogeneous class instances; use cell arrays only for intentionally heterogeneous or genuinely unknown types.
- Declare a property class whenever all accepted values share one class. Do not add size constraints to property declarations.
- Make implementation state `Access = private`. Use `SetAccess = private` for state that other classes only read. Grant broader access, including `?ClassName` access lists, only to the classes that need it.

### MATLAB Release Compatibility

- Keep project-owned MATLAB source compatible with every supported MATLAB release listed in `README.md`, starting from R2023a, and read source the same way on each of them. Follow the policy and the full list of R2023a-unavailable features in the MATLAB Release Compatibility section of `CONTRIBUTING.md` before adopting any MATLAB function, syntax, or option.
- For dictionaries, do not use `configureDictionary`, `lookup`, `insert`, or `remove`. Create empty dictionaries from typed empty inputs such as `dictionary(string([]), {})`, and remove entries with `d(key) = []`.
- Use `meta.*` metaclass names, not `matlab.metadata.*`, and test metaclass objects with `isa(value, "meta.class")` instead of comparing class names.
- Use only argument validators that exist in R2023a; for example, use size constraints instead of `mustBeRow`, `mustBeColumn`, `mustBeMatrix`, or `mustBeScalar`.
- When the code itself must differ between releases, isolate the difference in one adapter with a bounded fallback, gate it with `isMATLABReleaseOlderThan`, and record the verified releases in `doc/ARCHITECTURE.md`.

### Exceptions

- Preserve input fixtures, such as the MATLAB source in lexical test cases, as test data without imposing project coding conventions.

## Project Documentation

These rules apply to project-owned Markdown documents.

- Keep one idea per bullet and one topic per paragraph. Split a bullet or paragraph that grows past about 60 words. Use a table for parallel fields, options, or cases.
- Use each term a document defines with that single meaning throughout the document.
- State each fact in one owning document and link to it from others. Do not copy procedures, checklists, or option lists.
- Keep durable documents free of dated investigation notes, current-state narration, and fixed version numbers. Use placeholders such as `<version>`.
- Write each Markdown prose paragraph on one source line without hard-wrapping. Preserve structural line breaks.

## Verification

- Add or keep a test only as the Test Admission rules in the Testing section of `CONTRIBUTING.md` allow. Give each new test or test group its `Guarantee:` and `Failure mode:` comment.
- Keep an approved `Admission exception:` test within its recorded scope. To create or widen an exception, name the rule it violates and the reason, and obtain the maintainer's explicit approval.
- Before each commit, run the test files that cover the changed code, as described in the Running Tests section of `CONTRIBUTING.md`.
- When a change affects how omal reads source, record the case in `resources/LEXICAL_CASES.md` and verify it with `tools/probeLexicalCases.m`, as the MATLAB Release Compatibility section of `CONTRIBUTING.md` describes.
- Report completed test results and identify checks that could not be run.

### Long-Running Tests

- Avoid frequent polling during long-running tests.
- Prefer completion notifications or long waits based on recent test durations. Maintain process monitoring and durable logs without repeated model-side inspection.
- A wait timeout does not mean the test has stopped. Verify the existing process before restarting it.

## Git and Contribution Workflow

- Inspect the working tree before editing and preserve unrelated changes.
- Treat Git history as project documentation. Make coherent, independently reviewable commits that explain the progression of work.
- Proactively commit completed logical implementation units after relevant checks pass, and check `git status` before finishing a file-changing task.
- Keep commits focused and exclude unrelated changes.
- Prefer amending the relevant unpushed commit for corrections that preserve its purpose; create a new commit for distinct changes.
- Do not commit when explicitly instructed otherwise or when relevant tests fail.
- Keep investigation reports, experimental plans, benchmark results, and generated measurement artifacts out of the repository. Record durable architectural contracts in `doc/ARCHITECTURE.md`.

## License Notices

The project uses `GPL-3.0-or-later`.

- **MATLAB `.m` files:** Place the complete English GPL notice in a trailing block comment to preserve MATLAB's `help` and `doc` behavior. Copy the exact notice from an existing project-owned `.m` file.
- **Other project-owned source files:** Begin with the three-line SPDX license notice used by existing files of the same type.
- **Third-party files and input fixtures:** Preserve their original license notices.