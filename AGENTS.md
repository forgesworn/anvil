# forgesworn/anvil

A GitHub Action (reusable workflow + composite fallback) that publishes npm
packages with hard pre-publish gates: reproducible-build attestation, OIDC
trusted publishing, secret scan, exports-map check, lifecycle-script check,
and action-pin auditing. Core steps are pure bash (~1,900-line budget),
while the separate upload-only Forge handover path uses Node 24 built-ins
(`node:crypto` only, ~400-line budget, zero third-party packages).

## Build & Test

| Command | Purpose |
|---------|---------|
| `bats test/*.bats` | Run the full test suite |
| `shellcheck -x steps/*.sh steps/handover/*.sh` | Lint all step scripts (`-x` follows sourced `lib.sh`) |
| `node --check steps/handover/*.mjs` | Syntax-check the handover verifier |
| `wc -l steps/*.sh steps/handover/*` | Check both audit budgets before adding code |

CI (`.github/workflows/ci.yml`) runs both `shellcheck` and `bats` on push and
pull request to `main`.

## Structure

```
action.yml          Composite action (no reproducible-build gate)
.github/workflows/
  release.yml               Reusable workflow (four-job DAG, full protection)
  publish-forge-handover.yml Reusable upload-only Forge npm handover workflow
  auto-release.yml          Companion: push-to-main conventional-commit automation
  ci.yml                    CI: shellcheck + node --check + bats
steps/                      Core step scripts, all bash, all sourcing lib.sh
steps/handover/             Upload-only Forge handover scripts (~400-line budget)
test/                bats tests
docs/                Migration guides, comparison, design docs
examples/            Consumer setup guide
```

## Conventions

- British English throughout (`LICENCE`, "normalise", "optimise").
- Commit style: `type: description` (lowercase, imperative). No
  `Co-Authored-By` trailers.
- All step scripts source `steps/lib.sh` for shared helpers.
- Inputs default to safe values (`strict-action-pins` defaults to `true`,
  `reproducibility-mode` defaults to `strict`).

## Key Files

| File | Purpose |
|------|---------|
| `THREAT-MODEL.md` | Defended and explicitly-undefended surfaces; load-bearing |
| `steps/lib.sh` | Shared helpers (`header`, `log`, `warn`, `die`, `require_cmds`) |
| `llms.txt` / `llms-full.txt` | Agent-facing API reference; keep in sync with the source |

## Common Pitfalls

- **Audit budgets**: core bash across `steps/*.sh` must stay under ~1,900
  lines, and the upload-only `steps/handover/*` path has a separate ~400-line
  budget, so the whole action remains auditable in thirty minutes. Check
  `wc -l steps/*.sh steps/handover/*` before adding code.
- **Zero dependencies**: no npm packages, no compiled binaries, no fetched
  tooling. Core steps use only tools on the GitHub Actions runner image
  (bash, jq, gh, npm, shasum, awk, sed, find, grep); `steps/handover/*`
  uses only Node 24 built-ins (`node:crypto`, `node:fs`, `node:zlib`) for
  SLH-DSA verification and tar header inspection.
- **Threat model is load-bearing**: any change that expands the attack
  surface must update `THREAT-MODEL.md` first.
- **Non-goals**: multi-package release graphs (one package per release;
  a subpackage may be named via `package-json`, but anvil does not bump or
  publish several inter-dependent packages together), third-party Node
  dependencies inside the action, automated semver from commits as a
  release-blocking step (`verify` mode warns; `auto-release.yml` is a
  separate companion workflow, not a version-strategy value), dependencies
  not on the default runner image.
