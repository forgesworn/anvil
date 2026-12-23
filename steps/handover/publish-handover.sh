#!/usr/bin/env bash
# publish-handover.sh: verify a Forge npm-handover record + tarball and publish via OIDC.
#
# Never builds or packs code, runs npm publish with --ignore-scripts and the signed
# dist-tag, refuses long-lived npm tokens, and succeeds idempotently when npm
# already hosts the exact sha512 digest.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib.sh
source "${SCRIPT_DIR}/../lib.sh"

header "publish-handover"
require_cmds grep node npm

for var in HANDOVER_FILE TARBALL_FILE RELEASE_KEY EXPECTED_GITHUB EXPECTED_TAG EXPECTED_COMMIT; do
  [[ -n "${!var:-}" ]] || die "required env var $var is missing"
done
[[ -f "$HANDOVER_FILE" ]] || die "handover file not found: $HANDOVER_FILE"
[[ -f "$TARBALL_FILE" ]]  || die "tarball not found: $TARBALL_FILE"

if ! meta="$(node "${SCRIPT_DIR}/verify-handover.mjs")"; then
  die "handover verification failed"
fi

name=""
version=""
dist_tag=""
file=""
sha512=""
expired=""
while IFS='=' read -r key value; do
  case "$key" in
    name)     name="$value" ;;
    version)  version="$value" ;;
    dist_tag) dist_tag="$value" ;;
    file)     file="$value" ;;
    sha512)   sha512="$value" ;;
    expired)  expired="$value" ;;
  esac
done <<< "$meta"

for field in name version dist_tag file sha512 expired; do
  [[ -n "${!field}" ]] || die "verifier output missing $field"
done
[[ "$expired" == "0" || "$expired" == "1" ]] || die "unexpected expired flag: $expired"
[[ "$file" != *..* && "$file" != */* ]] || die "suspicious tarball filename: $file"
log "verified handover: $name@$version ($dist_tag) from $file"

# Enforce OIDC trusted publishing only (matching steps/publish-npm.sh).
[[ -z "${NPM_TOKEN:-}" ]] || die "NPM_TOKEN is set; use OIDC trusted publishing, not long-lived npm tokens"
SETUP_NODE_TOKEN_PLACEHOLDER='XXXXX-XXXXX-XXXXX-XXXXX'
if [[ -n "${NODE_AUTH_TOKEN:-}" && "${NODE_AUTH_TOKEN}" != "$SETUP_NODE_TOKEN_PLACEHOLDER" ]]; then
  die "NODE_AUTH_TOKEN is set; use OIDC trusted publishing, not long-lived npm tokens"
fi
[[ -z "${NPM_CONFIG_PROVENANCE:-}" ]] || die "NPM_CONFIG_PROVENANCE is set; use publishConfig.provenance instead"

for npmrc in .npmrc "${NPM_CONFIG_USERCONFIG:-}"; do
  [[ -n "$npmrc" && -f "$npmrc" ]] || continue
  if grep -E '(^|[/:])(_authToken|_auth|_password)[[:space:]]*=' "$npmrc" \
       | grep -vqE '=[[:space:]]*\$\{NODE_AUTH_TOKEN\}[[:space:]]*$'; then
    die "npm auth material found in $npmrc; remove token auth before publishing"
  fi
done

registry_url="${REGISTRY_URL:-https://registry.npmjs.org}"
[[ "$registry_url" =~ ^https?://[^[:space:]]+$ ]] || die "invalid REGISTRY_URL: $registry_url"

# Registry idempotency check before checking expiry: an identical sha512 already
# published succeeds cleanly even if the handover has since expired.
view_err="$(mktemp)"
trap 'rm -f "$view_err"' EXIT
if registry_integrity="$(npm view --registry "$registry_url" "${name}@${version}" dist.integrity 2>"$view_err")"; then
  registry_integrity="${registry_integrity//$'\r'/}"
  if [[ -n "$registry_integrity" ]]; then
    if [[ "$registry_integrity" == "$sha512" ]]; then
      ok "${name}@${version} already on registry with matching integrity; nothing to publish"
      exit 0
    fi
    warn "registry integrity: $registry_integrity"
    warn "handover sha512:    $sha512"
    die "${name}@${version} on registry does not match signed handover tarball"
  fi
else
  if ! grep -qE 'E404|is not in this registry|code E404' "$view_err"; then
    warn "npm view failed with a non-404 error:"
    cat "$view_err" >&2 || true
    die "cannot confirm registry state for ${name}@${version}; refusing to publish"
  fi
  log "${name}@${version} not on registry (E404); checking validity before publish"
fi

if [[ "$expired" == "1" ]]; then
  die "handover has expired and ${name}@${version} is not on the registry"
fi

log "running dry-run first (--ignore-scripts --tag $dist_tag)"
if ! npm publish --dry-run --ignore-scripts --tag "$dist_tag" --access public --registry "$registry_url" "$TARBALL_FILE"; then
  die "npm publish --dry-run failed"
fi

if [[ "${DRY_RUN:-0}" == "1" ]]; then
  warn "DRY_RUN=1 set; skipping real publish"
  exit 0
fi

log "publishing $TARBALL_FILE with --ignore-scripts --tag $dist_tag"
if ! npm publish --ignore-scripts --tag "$dist_tag" --access public --registry "$registry_url" "$TARBALL_FILE"; then
  die "npm publish failed"
fi

ok "${name}@${version} published under dist-tag $dist_tag"
