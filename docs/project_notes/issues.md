# Issues / Work Log

## Entries

### 2026-12-09 - #1: Set up the delivery workflow from skriv

- **Status**: Completed on branch `chore/1-workflow-setup` (PR pending review)
- **Description**: The repo now works the way skriv does.
  - **Process:** `CLAUDE.md` holds the delivery loop (issue, worktree branch, `make check`, polish, PR); `docs/project_notes/` holds the ADRs, key facts, bug log and this log; the `polish-branch` skill is copied from skriv.
  - **Tooling:** `.mise.toml` (node, pnpm), a Makefile (`setup`, `build`, `run`, `lint`, `format`, `check`), Prettier + ESLint for `extension/`, swift-format (from Xcode) for `Oversetter/`. Existing code was reformatted once, in its own commit.
  - **CI:** extension format and lint on Ubuntu; swift-format lint and both builds on the `xcode-27` runner with Xcode 27.2 pinned.
  - **Docs:** `handoff.md` moved to `docs/plans/2026-12-04-on-device-translation-design.md` with its markdown restored; README and MIT license.
- **URL**: https://github.com/bhendo/oversetter/issues/1
- **Notes**:
  - **Repo settings, applied directly (not in the diff):** visibility public; merge commits only, PR title and body as the commit message; head branches deleted on merge; ruleset `Protect main` (PR required, merge method `merge`, no force push or deletion, no bypass). See ADR-003
  - **Why public:** the free plan refuses rulesets and branch protection on private repos, and macOS minutes count 10x there
  - **Formatting choices:** 4-space indentation in both Prettier and swift-format to match the Xcode template and the existing JS, so the reformat only rewrapped lines past 100 columns and fixed indentation in `SetupView.swift`
  - **No tests yet:** filed as #2. `make check` is format, lint and both builds
  - **CI unverified until this PR's first run** (the `xcode-27` label and `/Applications/Xcode_27.2.app` come from the runner image's readme)
