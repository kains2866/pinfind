# Pinfind

Read [README.md](README.md), [NOTICE.md](NOTICE.md) and the [development guide](docs/DEVELOPMENT.md).
If this checkout is inside `pinfind-workspace`, also read `../AGENTS.md` and
the handoff it links. Standalone checkouts need only the repository documents.
Pinfind includes MIT-licensed upstream code. Preserve the
upstream and third-party notices when modifying or distributing it.

## Working on Pinfind

- Check `git status --short --branch`, `git remote -v` and `gh repo set-default --view`
  before starting work. Preserve existing changes. Use focused development branches
  and target `main` on `kains2866/pinfind` for Pinfind pull requests.
- `origin` is `kains2866/pinfind`. Use `upstream` (see [provenance](NOTICE.md)) for
  reading and fetching changes. Keep issues and pull requests on Pinfind unless
  the maintainer explicitly requests an upstream contribution.
- Pinfind uses `io.github.kains2866.pinfind` for its identity and storage, with
  `kains-pinfind` links. Keep the upstream updater disabled. Use only Pinfind's
  stable GitHub releases. Standard distribution uses Apple Development signing,
  Sparkle and a signed DMG without Apple notarization. Keep the first-launch
  instructions in both READMEs. Only signed distribution builds embed Sparkle. See
  [updates](docs/UPDATES.md) and `scripts/verify-isolation.py` before changing this.
- Keep former names in [historical references](docs/references/README.md),
  attribution, licenses and README credits. Use `PINFIND_TEST_PROFILE` for
  isolated Debug fixtures. Never exercise migration against a personal profile.

## Where to work

The SwiftPM package targets macOS 14+ on Apple silicon and uses Swift 5 language mode.
`Sources/Pinfind/main.swift` connects the AppKit/SwiftUI app to `PinfindExtension`.

| Area | Location under `Sources/` | Tests under `Tests/` |
| --- | --- | --- |
| File matching, pinyin, indexing and events | `CPinfind/`, `PinfindCore/` | `PinfindCoreTests/` |
| Search panel, settings and local conversations | `PinfindApp/`, `PinfindApp/AITopics/` | `PinfindUITests/` and the relevant provider tests |
| OCR, document extraction and content index | `PinfindContent/` | `PinfindContentTests/` |
| Optional local inference | `PinfindSemanticCore/`, `LlamaRuntime/`, `SemanticWorker/` | `PinfindContentTests/` for integration |

## Validation

Run commands from the repository root. For documentation changes, check links,
`git diff --check` and both Python checks below. For code changes, prepare the
pinned runtime before running Swift tests. The model weights are optional.

```sh
python3 scripts/verify-isolation.py
python3 scripts/check-distribution.py
```

```sh
source scripts/swift-environment.sh
bash scripts/build-llama.sh
nice -n 15 env CI=true swift test --jobs 1 --filter M7SearchTests
```

`M7SearchTests` is an example for filename queries. Substitute the affected suite.
Report failures and skips separately. Reserve `CI=true swift test --jobs 1` for
broader validation. Run benchmarks separately. Use `bash scripts/build-app.sh --debug`
for `build/debug/Pinfind.app`. Omit `--debug` for the release build. Use
`bash scripts/package.sh` for a local arm64 archive and checksums in `dist/`.

## Project safeguards

- Keep Chinese/English UI copy in sync. Avoid per-entry heap work in search loops.
- Do not commit models, indexes, credentials, build output or personal file fixtures.
- Use synthetic data and DEBUG snapshots for UI checks, not the user's disk.
- Build the pinned runtime before Swift; run affected tests and distribution checks.
- Do not change private/public visibility, enable Pages, activate funding or publish
  a public release without the maintainer's explicit instruction.
- Avoid unrelated edits. No installation or permissions changes during packaging.

- GitHub Release descriptions are version changelogs only: additions, improvements
  and fixes. Keep licensing, attribution, installation and validation details in
  the project documentation, not in the Release body.

## UI contract

Before any UI change, read `docs/UI-DESIGN-SYSTEM.md`. The approved native main
window is the visual baseline. Use Theme tokens, PanelSurface, GlassSection,
GlassButton, GlassListRow and existing ChromeButton/scroll components; do not
invent a feature-specific palette or plain system-form layout. App-owned surfaces
use light or dark neutral glass, with matching title bars and clear action hierarchy.
Inherit the application appearance and observe the shared glass strength. Keep the
search header to two rows for ordinary queries and single-category searches.
Update the design contract and shared component together when introducing a new
pattern. Record bilingual synthetic native screenshots and actual interaction
checks for affected flows; compilation or screenshots alone are not UI acceptance.
