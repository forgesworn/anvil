# Changelog

## 0.13.0 (2026-12-24)

### Features

- count only commits that touch given paths: the `commit-paths` input (`COMMIT_PATHS` for `parse-commits.sh`) limits the version bump, the changelog and the `verify` check to commits touching one of the listed git pathspecs, so a `feat:` that changes only a demo or a website no longer releases the package



## 0.12.0 (2026-12-23)

### Features

- add upload-only Forge npm handover workflow (`publish-forge-handover.yml`) and zero-dependency SLH-DSA-SHA2-128s handover verifier (`steps/handover/*`) (#19)

### Security & Fixes

- pin reusable workflow checkouts to `job.workflow_sha` with explicit SHA verification across `release.yml`, `auto-release.yml`, and `publish-forge-handover.yml` (#19)
- pass `--registry` explicitly to `npm view` and `npm publish` in `steps/publish-npm.sh` and `steps/handover/publish-handover.sh` (#19)
- enforce strict canonical JSON without duplicate keys and `now >= expires-at` expiry checks in `verify-handover.mjs` (#19)
- update `self-release.yml` to tag and release merged commits on protected `main` without pushing directly to `refs/heads/main` (#19)



## 0.11.1 (2026-12-17)

### Bug Fixes

- resolve exports targets from the package directory



## 0.11.0 (2026-12-16)

### Features

- release a subpackage named by package-json



## 0.10.2 (2026-10-18)

### Bug Fixes

- insert auto-release CHANGELOG entries above the first version heading (#13)



## 0.10.1 (2026-05-03)

### Bug Fixes

- accept setup-node placeholder NODE_AUTH_TOKEN and npmrc template (#8)



## 0.10.0 (2026-04-23)

### Features

- lock publish to OIDC and a protected GitHub Environment (#6)



## 0.9.0 (2026-04-23)

### Features

- add verify-lifecycle-scripts gate for install-hook defence (#5)



## 0.8.9 (2026-04-18)

### Bug Fixes

- create annotated tags so --follow-tags actually pushes them (release)



## 0.8.8 (2026-04-18)

### Bug Fixes

- double tag-propagation retry budget to 60s (auto-release)



## 0.8.7 (2026-04-17)

### Bug Fixes

- route reproducibility-mode input through env in the new validation step
- support subpath pattern exports and document anchor limitation
- validate reproducibility-mode input and tighten workflow consistency
- harden record-tarball filename validation and publish-npm diagnostics



## 0.8.6 (2026-04-16)

### Bug Fixes

- wait for tag ref propagation before dispatching release



## 0.8.5 (2026-04-13)

### Bug Fixes

- preserve non-blocking semantics of warn reproducibility-mode
- tighten changelog-extract to word-bounded version match and sanitise name in verify recipe
- serialise auto-release runs on the same branch
- harden npm pack JSON parse against prepack-script injection
- verify-action-pins parses quoted uses: lines correctly
- close reproduce-skipped bypass in strict mode



## 0.8.4 (2026-04-12)

### Docs

- add no-warranty disclaimer near top of README for Marketplace listing

## 0.8.3 (2026-04-12)

### Docs

- tighten action.yml description for Marketplace card display
- add sponsor badge and funding section
- add composite-action signpost in Quick start for Marketplace visitors

## 0.8.2 (2026-04-12)

### Bug Fixes

- strip lifecycle-script stdout before parsing npm pack --json



## 0.8.1 (2026-04-12)

### Bug Fixes

- remove invalid runner.temp from publish job-level env



## 0.8.0 (2026-04-12)

### Features

- bridge auto-release to release.yml via workflow_dispatch



## 0.7.0 (2026-04-12)

### Features

- chain auto-release publish into release.yml via workflow_call
- release workflow accepts explicit tag input



## 0.6.0 (2026-04-12)

### Features

- create or update Release to support chained auto-release flow

## 0.5.1 (2026-04-12)

### Bug Fixes

- include repo root in context7 indexed folders



## 0.5.0 (2026-04-12)

### Features

- conventional commit versioning (`version-strategy: verify`)
- `auto-release.yml` companion workflow for push-to-main automation
- wider ecosystem positioning (migration guides, comparison doc)

### Bug Fixes

- add .env, key material, and IDE patterns to .gitignore
- harden CI/CD workflows against expression injection and credential leaks
- harden scripts against injection, path traversal, and fragile patterns

## 0.4.1 (2026-04-11)

### Bug Fixes

- fix scoped-package registry URL in artefact integrity verify recipe
  (`@scope/pkg` tarballs got a 404; hashes were always correct)
- add 4 regression tests for scoped/unscoped URL construction

## 0.4.0 (2026-04-11)

### Features

- **multi-runner reproducible-build attestation** (flagship): two parallel
  CI builds on independent runners must produce byte-identical tarballs
  or the release is blocked
- four-job DAG: build-a, build-b, reproduce, publish
- `normalise-mtimes.sh`: touch all files to SOURCE_DATE_EPOCH for
  deterministic tar headers
- `compare-tarball-meta.sh`: reproducibility gate (strict/warn/off)
- canonical tarball uploaded as GitHub Release asset
- `reproducibility-mode` input (default: strict)

### Stats

- 2 new step scripts, 16 new bats tests (59 total)
- ~1250 lines of bash (inside 30-minute audit budget)

## 0.3.0 (2026-04-11)

### Features

- **artefact integrity bundle**: sha256 + sha512 integrity block appended
  to every GitHub Release body with a one-line verify recipe
- `record-tarball.sh`: pack once, hash, write tarball.meta for the pipeline
- `publish-npm.sh`: upload the exact recorded tarball (no re-pack)
- `verify-action-pins.sh`: warn/fail on unpinned `uses:` refs in consumer
  workflows (warn-only by default, `strict-action-pins: true` to fail)

### Stats

- 2 new step scripts, 13 new bats tests (43 total)
- ~1000 lines of bash


