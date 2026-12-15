# CI

The detail behind `AGENTS.md` "CI/CD": the workflows, the build tiers, the native library jobs, the
caches, the private procgen submodule, the determinism workflow, and the CI-only failure modes. The
release steps are `AGENTS.md` "Cutting a release" and [RELEASE_CHECKLIST.md](RELEASE_CHECKLIST.md);
signing is [CODE_SIGNING.md](CODE_SIGNING.md).

## Workflows and engine

`.github/workflows/build.yml` exports Windows, macOS and Linux builds. It uses the
`barichello/godot-ci:4.7.2` container, the same engine as local testing (`GODOT_VERSION` in the
workflow and both job images are kept in step).

## Build tiers

build.yml's `plan` job picks one of three tiers:

- **verify** (a push to `main`): native Linux and Windows, the test job (tests, lint, Linux parity)
  and Windows parity, and nothing else; about 14 minutes, with the test job (about 12 minutes) as the
  long pole (run 41942937007, 2026-11-05).
- **full** (the nightly at 10:00 UTC, skipped when `main` has not moved in 25 hours, and a manual
  dispatch, whose default tier it is): verify plus the macOS library and parity, the three exports,
  Windows signing and macOS signing and notarization (so an expired certificate or Apple agreement
  shows up at night), publishing nothing; about 21 minutes (run 41944687934; Windows signing 1
  minute, macOS signing and notarization 2.6 minutes).
- **publish** (a `v*` tag, or a dispatch with `tier=publish`): full plus the GitHub release and the
  Steam `testing` upload.

native.yml and native-parity.yml take a `skip_macos` string input (a string so native.yml's own
`ci/**` push trigger, where inputs are empty, still builds macOS). A newer push to `main` cancels a
verify run still going (concurrency group `build-<ref>-verify`), so `gh run watch <id> --exit-status`
on a superseded push ends canceled, not green: watch the newest push's run. Tag and dispatch runs are
never canceled. Why tiers: a push that ran the whole release chain took 18 to 38 minutes with the
macOS jobs queueing and published a Steam testing build for every merge.

## Job graph

native, then the test job, the Windows and macOS parity jobs and the three exports side by side;
sign-windows and sign-macos need the exports, the test job and native-parity, and the release and the
Steam upload need signing, so nothing is signed, released or uploaded from a run whose tests or
parity failed (its export artifacts expire after a day). That graph is the full tier.

## The native library

build.yml first calls `.github/workflows/native.yml`, which builds `native/`
(`docs/systems/scatter.md` "Native path") debug and release for Linux x86_64 (in
`quay.io/pypa/manylinux_2_28_x86_64`, glibc 2.28), Windows x86_64 (cross-built on Linux with
llvm-mingw `20261006` on msvcrt, the local toolchain) and macOS universal (minimum 10.12 / 11.0), as
artifacts `native-<platform>-<target>` that each carry `native/tt_scatter.gdextension` too.
`native-parity.yml` then runs `test_scatter_native` with the official 4.7.2 binary on Windows and on
macOS (arm64, and x86_64 under Rosetta), debug and release libraries, beside the test job, which runs
Linux's (release library first, then the full suite with the debug one). The three export jobs run
beside them too (they need only native) and download every library; Godot puts the release library
beside `TTSim.exe` and `TTSim.x86_64` and into `TTSim.app/Contents/Frameworks/`. sign-windows signs
the exe, the native library's DLL and GodotSteam's DLL by name (never Valve's `steam_api64.dll`,
which keeps Valve's signature); sign-macos signs the Frameworks dylibs before the executable and the
app; the Steam depots take the whole folders.

The build fails on a compile command without `-ffp-contract=off`, a DLL importing a C or C++
runtime other than `msvcrt.dll`, a fused multiply-add in either macOS slice, a Linux library needing
a newer glibc than the 4.7.2 export template, a parity mismatch, or a parity test left pending.
Scripts: `.github/native/` (`build.sh`, `check_glibc.sh`, `parity.sh`).

## Tests in CI

build.yml `test` and native.yml `branch-check` run the sharded runner, `tools/gut_shards.gd`
(`CLAUDE.md` "Pre-Push Gate" has its flags and the two-leg split). The Linux runner has 4 cores and
16 GB (printed in the step). Measured on branch `ci/gut-shards`: 4 shards took 4.4 minutes but three
wall-time budget tests failed under the load (sculpt raise per-frame parts, two 200 ft map budgets);
2 shards took 5.75 minutes, green; the serial run took 7.8 to 11.3 minutes. Do not raise `-n` past
half the cores without rechecking those budgets. The step fails if any shard log under
`~/.local/share/godot/app_userdata/TTSim/gut_shards/` holds 'the native library is not built' (a
pending count cannot serve, since one golden-rows test is pending on every non-Windows run).

## Import cache

Every job that imports the project first restores `.godot/imported` through
`.github/actions/import-cache` (its header has the model and the probe): key
`import-<OS>-<Godot version>-<hash of the git blob ids of every imported asset and its sidecar>`,
with `restore-keys` on the prefix so a changed asset imports only itself. Godot skips an asset whose
source and imported files still match their md5, whatever the modification times, but it does not
notice a sidecar-only change without its filesystem cache, so after a partial restore the action
deletes the imports of every asset whose sidecar line changed. The test job (main) or the branch
check (branches) saves the Linux entry and each parity job its own OS's, right after the import; the
export jobs only restore. Branch entries are scoped to the branch; main cannot read them.

Measured on `ci/import-cache` (2026-10-22, runs 39852154818 and 39854620355): a miss imports in 2:44
on Linux and Windows and 5:59 on macOS; an exact hit restores in 2-4 s and imports in 13 s (Linux),
21 s (Windows) and 15 s (macOS). Entries: Linux 177 MB, Windows 23 MB and macOS 26 MB (the parity
jobs import only the plain git assets, the LFS ones being pointer files there), so each asset change
adds about 230 MB until old entries age out (7 days unused). The LFS entry (`lfs-<hash>`, about
163 MB) must never be evicted and is read by every run, so least-recently-used eviction at the 10 GB
limit takes old import entries first.

## Testing CI changes without publishing

A `workflow_dispatch` of build.yml from a branch is safe as long as its tier is not `publish`:
`gh workflow run build.yml --ref <branch> -f tier=verify` (or `full`, the default, which also
exports, signs and notarizes) publishes nothing; never pass `tier=publish` from a branch. Pushing a
`ci/<topic>` branch also runs native.yml (its `push` trigger) alone with the parity jobs and a
branch-only check in the godot-ci container (the glibc check, Linux parity and the full suite with
the library, the three presets exported with their files listed). Nothing is signed, released or
uploaded; what stays unproven until a `main` push is the signing (it needs the secrets) and the Steam
upload. The branch check takes LFS objects from build.yml's Actions cache, restored only and checked
out offline (`git lfs checkout`), and the parity jobs need none, so branch runs spend no LFS
bandwidth.

## procgen is private: CI reads it with a token

`procgen/` is a git submodule of the private `shoha/procgen`; the default `GITHUB_TOKEN` cannot read
another private repo, so `submodules: true` fails the Native jobs ("repository not found") and skips
everything after them. Only godot-cpp is fetched in native.yml
(`git submodule update --init native/godot-cpp`), and every job that imports the project (build.yml
`test` and export, native-parity.yml, native.yml `branch-check`) runs
`.github/actions/procgen-submodule` after its checkout, which fetches `procgen/` with the repository
secret `PROCGEN_READ_TOKEN` (a fine-grained personal access token, repository access only
`shoha/procgen`, Contents read-only; the action's header has the creation steps and
`gh secret set`). The token reaches git through `GIT_CONFIG_*` env vars, never the command line or
the repo config. Callers of native-parity.yml pass `secrets: inherit`. The token expires: renew it
before then (a missing or expired token fails the step with a clear message).

## Determinism workflow

`.github/workflows/determinism.yml` is a separate workflow (no `needs` link either way, no release,
signing or Steam effect) that runs `tools/determinism_report.gd` on ubuntu, windows and macos
(arm64, and x86_64 under Rosetta) with the official 4.7.2 binary and prints MATCH/DIFF for every
pinned digest (procgen's building cases, the self-check, the starter structures). Which platforms
run: a `main` push touching `procgen`, `libraries/core/structures/`, the structure scripts or the
fixture runs Linux and Windows only; macOS (arm64 and Rosetta) runs at night (10:30 UTC) when such a
push-triggered run happened in the last 25 hours, on a `v*` tag, and on `workflow_dispatch`
(`gh workflow run Determinism --ref ci/<topic>`), so a macOS-only difference shows within a day and a
tag always has all three. The tag run does not gate the release, so look at it before pushing a tag.
A `plan` job builds the platform list (a job-level `if` cannot read the matrix); a Godot version bump
edits its table. The workflow uses the `procgen-submodule` action and the shared LFS cache steps (the
core library is not served from pointer files). A red run means a real cross-platform divergence:
`docs/systems/structures.md` "Determinism" says how to read the DIFF lines.

## CI-only failures

A red CI with a green local gate has come from environment differences:

- **LFS pointer files.** The Windows and macOS parity jobs need the real core library files
  (`libraries/core`, GLBs and surface PNGs in LFS): without them no biome serves and
  `test_scatter_native` sees 0 rows. The parity jobs restore build.yml's LFS cache (one cross-OS
  entry, `enableCrossOsArchive: true` on every LFS cache step) and `git lfs pull`.
- **Hidden files.** `DirAccess.get_files_at` and `get_directories_at` skip dot-names on Linux and
  macOS but not on Windows, so a test that looks for a `.git` folder or `.DS_Store` sees it only
  locally; list with `DirAccess.open` and `include_hidden = true` (`LibraryImporter._listing`).
- **Per-frame caches.** `PaletteLibrary.get_palette` compares the registry configuration once per
  process frame, so a test script that starts in the frame of the last read can believe a scratch
  world's palette (`unknown asset id` in `test_scatter_apply` on Linux, flaky); `LibraryRegistry`'s
  root and settings setters force the recheck.

Read a CI failure with `gh run view <id> --log-failed` through a filter (`Failing`,
`FAILED res://`, `[Failed]`), never saved to a file. Test CI changes on a `ci/<topic>` branch first.

## What a release contains

All three presets in `export_presets.cfg` share one `exclude_filter`: `tests/`, `tools/`, `docs/`,
`addons/gut/`, `addons/validation_bridge/`, the editor-only addons (`icon_explorer`, `theme_gen`,
`theme_gen_save_sync`, `surface_bake_export`), `assets/splash/` and `themes/*.gd` (the theme
generators; the game loads `themes/generated/paper_theme.tres` and `glass_theme.tres`). Measured on a pack-only export of the Windows preset on
2026-10-09: 3014 files and 106.2 MB without the filter, 1731 files and 83.9 MB with it. Without it,
`all_resources` also ships `tools/mcp/node_modules/*.json` and any gitignored PNGs under `docs/`. A
new dev-only folder belongs in that filter on all three presets, and runtime code never loads from
an excluded path. `godot --headless --path . --export-pack "Windows Desktop" <dir>/x.zip` needs no
export templates and lists what ships.

## What publishes

Only the publish tier: a `v*` tag, or a dispatch with `tier=publish`. It creates the GitHub release
(a prerelease `v<version>-build.<sha>` for a non-tag dispatch) with all three platform zips, and
deploys the build to the Steam app's `testing` branch (`releaseBranch: testing` in
`.github/workflows/build.yml`). The default Steam branch only changes on a release you set live. A
`main` push publishes nothing, so testers get a build when a tag or a publish dispatch says so.
`UpdateManager` checks for new GitHub releases and prompts in-app updates.
