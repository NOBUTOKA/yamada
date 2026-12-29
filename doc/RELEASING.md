# Releasing yamada

For maintainers preparing a release, this guide covers candidate validation, versioning, publication, and ongoing release maintenance.

## Branches and Publication

Use the [contributor workflow](../CONTRIBUTING.md#branch-workflow): focused work branches and pull requests into `main`, with no permanent `develop`. `main` holds verified integrated development for the next release. Use a release branch only when stabilization or maintenance must proceed in parallel with development.

Preserve cohesive commits when merging. Use a merge commit or rebase merge for a pull request whose commits explain separate steps; squash merging is suitable only for a pull request that forms one cohesive change.

## Version Policy

Use `major.minor.patch`: `1.0.0` for the first stable release, `1.0.1` for compatible fixes, `1.1.0` for compatible feature additions, and `2.0.0` for breaking changes. Compatibility includes supported input source, preservation and generation behavior, and documented user workflows, not just callable MATLAB APIs. Describe intentional compatibility changes in release notes. MATLAB release compatibility such as R2024a is a separate setting.

Use `1.0.0` in Toolbox metadata, `v1.0.0` as the Git tag, `v1.0.0` as the GitHub Release title, and `yamada-1.0.0.mltbx` as the asset name. Set the Toolbox version in the release metadata, enter the tag exactly as the GitHub Release title, and verify the asset name uses the same version. Keep the Toolbox UUID stable across versions.

Give each release a `## <version>` heading in `CHANGELOG.md`, newest first, with the version exactly as in the Toolbox metadata. **Help > Check for Updates** reads `CHANGELOG.md` at the latest tag and shows the sections between the running and latest versions, so a section under any other heading form is not shown to users.

The version, permanent UUID, author, public contact, description, and compatibility are defined in [`resources/toolbox.json`](../resources/toolbox.json). Use [`buildYamadaToolbox`](../dev/release/buildYamadaToolbox.m) to create a candidate, input manifest, and `.mltbx.sha256`; see the [build procedure](../dev/release/README.md). The default output is ignored under `build/`. Existing candidates are not overwritten.

## Repository Settings

A repository administrator configures GitHub Settings > Rules > Rulesets with an active branch ruleset targeting `main`. Inspect any existing rules before adding another ruleset because overlapping rules also apply.

- Require a pull request before merging, with zero required approvals for sole-maintainer operation.
- Restrict deletions and block force pushes. Do not configure routine bypass actors.
- Do not require Code Owner approval or approval of the most recent push for sole-maintainer operation.
- Required status checks may name the **MATLAB tests** jobs. The local R2023a UI result is not a status check; maintainers inspect it in the pull request.
- Keep at least one merge method available that preserves individual commits.

Apply equivalent protection to maintenance branches when they are created. Enable Issues for bug reports and Discussions for questions. Keep the default branch as `main`. Automatic work-branch deletion is optional; retained maintenance branches must not be deleted inadvertently.

GitHub documents these controls in [Available rules for rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets).

## Prepare the Release

1. Confirm the version's supported feature set against `SPECIFICATION.md`. Classify known issues as release blockers or documented limitations. Source loss, corrupt saves, execution of input application code, and failure of essential installed workflows block publication.
2. Confirm the MATLAB releases, platforms, and required products actually verified. The current targets are R2023a through R2026b; complete the two GitHub Actions test groups and the local checks below, and declare only platforms validated for the artifact. Audit internal MATLAB dependencies and their failure behavior.
3. Reconcile README, specification, examples, and release notes with the implementation. Document installation, update, removal, limitations, and bug reporting. Use `yamada` as the normal launch command; reserve handle-returning forms for development and tests.
4. Audit runtime resources and redistribution rights. Package runtime MATLAB code, the JSON catalog of every verified release, `EditorInteractionOverlay.html`, `RootResizeGuide.html`, `SourceDiffPreview.html`, the bundled waitForFigureLayout runtime and license, license notices, and appropriate user documentation. Explicitly exclude development tools, tests, investigation reports, logs, repository metadata, and build output.
5. Review the explicit packaging inputs and metadata, then build on R2026b, the declared maximum release, with the documented `matlab.addons.toolbox.ToolboxOptions` and `matlab.addons.toolbox.packageToolbox` procedure. Include the Apps gallery entry alongside the documented command, and verify both paths using the installed candidate.

## Validate the Candidate

Record the source commit, MATLAB release/update, operating system, commands, completed test summaries, and artifact SHA-256. Keep generated logs and measurement artifacts in ignored local results or the investigation branch.

- On GitHub, open **Actions → MATLAB tests → Run workflow** and select the branch containing the release candidate. Verify the run's source commit matches the candidate. The first group runs R2023a without the `ui` tag and the full suite on R2023b, R2024a, and R2024b. The second group runs the full suite on R2025a, R2025b, R2026a, and R2026b. Each release uses five jobs. Retain the results from both groups.
- In a graphical local R2023a session, run `runYamadaFullTestPartition("ui")` as described in [Testing](../CONTRIBUTING.md#testing). Run the desktop-mode checks below in the environments affected by the candidate, including the launch and Preview paths that depend on the MATLAB desktop. Also run relevant HTML/JavaScript checks and applicable static and convention checks.
- Build from the final intended source commit. Install the resulting Toolbox with the source checkout absent from the MATLAB path and confirm the resolved entry point belongs to the installed copy.
- Launch with `yamada` without parentheses or an output assignment. Verify the app survives startup and cleans up correctly when closed.
- Open **Help > About yamada** and verify it shows the release version without `+dev`. Verify the Help documents open at the `v<version>` tag.
- Exercise New/Open, component and property editing, the diagnostics area, Diff Preview, Save/Save As, and reopen. Cover subtree operations, rename, callback management, and Undo/Redo.
- Verify source preservation and non-execution of input code. Exercise cancellation, external changes, save failures, Japanese and space-containing paths, and startup from another working folder.
- Check runtime resource discovery, cleanup of figures/listeners/timers, and uninstallation. For updates, test replacement of an installed earlier version and verify the stable Toolbox identity and resolved paths.

If candidate code or packaged contents change, repeat affected checks and rebuild. Final validation must identify the exact commit and artifact to publish, including after integration into `main` or the target maintenance branch.

## Publish

1. Sign the final release commit, build from it, complete final artifact acceptance, and prepare the detached `.mltbx.asc` signature, as the [build procedure](../dev/release/README.md#final-source-and-signatures) describes.
2. Prepare a draft GitHub Release using the [title and body template](../dev/release/RELEASE_TEMPLATE.md). Include the version, source commit, `.mltbx`, `.mltbx.asc`, `.mltbx.sha256`, supported environments, installation and `yamada` launch instructions, features, known limitations, and changes from the prior release. GitHub's automatic source archives are distinct from the installable Toolbox asset.
3. Review the installer, detached signature, checksums, and Release text together before publishing.
4. GPG-sign the `v<version>` tag pointing to the accepted source commit, then push the tag and publish the matching assets. Verify that source identity, Toolbox metadata, asset name, checksum, and release notes agree. Resolve any signing failure before publishing.
5. Download the published asset and verify its checksum and public documentation links. Record completion without committing generated measurement reports to `main`.

Never move a published tag or replace its artifact to repair a release. Explain serious known problems on the Release page, direct users to a safe version, and publish a new patch release.

## After Release

Monitor issues and reproduce reports with the installed version and stated environment. Route fixes through work branches and pull requests. Continue normal development on `main` without changing published tags.

If `main` already contains later features, create `release/<major>.<minor>` from the published tag to maintain that release line. Prefer fixing on `main` and backporting only required commits through a maintenance pull request. For a maintenance-only fix, explicitly assess and record applicability to `main`. Validate and publish each patch using the same candidate and publication gates.

Keep completed work out of `ROADMAP.md`; preserve unfinished successor work and consolidate durable implementation contracts in `doc/ARCHITECTURE.md`.
