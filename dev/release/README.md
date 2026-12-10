# Building yamada release candidates

For maintainers building and signing a Toolbox candidate, this guide describes the build inputs, output files, and signing command.

Add `dev/release` to the MATLAB path and run `buildYamadaToolbox`. The build requires MATLAB R2026b, the declared maximum release, on Windows, because the packager rejects a maximum release newer than the running one. Its default output is the ignored `build/<version>` directory; pass a new output folder to keep multiple candidates. Existing output files are never replaced.

```matlab
addpath(fullfile(pwd, "dev", "release"));
artifacts = buildYamadaToolbox;
```

[`resources/toolbox.json`](../../resources/toolbox.json) is the authoritative source for the display name, package name, version, permanent UUID, author, public email, summary, description, package README path, release compatibility, and the copyright notice, trademark notice, and project and File Exchange addresses shown in the About dialog. The packager explicitly selects runtime code, resources, user documents, screenshots, and the project-owned example. Only the installed distribution root is added to the MATLAB path. The Apps gallery launches `yamada.m` directly.

The build produces the `.mltbx`, `.mltbx.sha256`, and a local `build-manifest.json` with the source commit, dirty-state flag, MATLAB version, selected input hashes, and artifact SHA-256.

- `buildYamadaToolbox` reads the commit and dirty state from Git before and after packaging, so it requires Git. Always build release candidates with it.
- The packaging step, `packageYamadaToolbox`, takes the source identity from its caller; tests pass a fixed identity so they do not need Git.
- A build from a dirty tree is a development candidate, not a publishable release.
- Timestamps and packager metadata vary between runs. Reproducibility means the same source selection and configuration, not byte-identical archives.

## Final source and signatures

GPG-sign the final release commit on a work branch. Integrate it through a PR while preserving the signed commit; a merge commit can have a different signature. The release tag and package manifest must identify that signed source commit. If a separate merge commit is used, verify the intended release tree and repeat affected acceptance checks after integration.

Build from that signed commit in a clean checkout, complete candidate validation, and prepare its detached signature using either command below.

```powershell
./dev/release/Complete-YamadaRelease.ps1 -Artifact ./build/<version>/yamada-<version>.mltbx -SigningKey <signing-key>
```

From Command Prompt, pass the artifact path and signing key as positional arguments. The launcher uses PowerShell 7 (pwsh.exe on PATH) to run the same signing checks.

```cmd
dev\release\Complete-YamadaRelease.cmd "build\<version>\yamada-<version>.mltbx" "SIGNING-KEY"
```

The script checks candidate identity, SHA-256, clean-build provenance, integration into `main` or the matching maintenance branch, and the release commit's GPG signature before invoking GnuPG. GnuPG may request a passphrase, PIN, or hardware-key confirmation. A signing error is a publication blocker. Keep the detached signature outside the Toolbox.

Publish the accepted `.mltbx`, its `.mltbx.asc`, and `.mltbx.sha256` as Release assets. Keep the build manifest as local verification evidence. Sign the `v<version>` tag and make it point to the same release source commit.

See the [release procedure](../../doc/RELEASING.md) for candidate acceptance and publication.
