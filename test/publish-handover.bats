#!/usr/bin/env bats

# Tests for steps/handover/verify-handover.mjs and steps/handover/publish-handover.sh.

load helpers

setup_file() {
  SUITE_DIR="$(mktemp -d -t anvil-handover-suite.XXXXXX)"
  export SUITE_DIR
  node - <<'GEN'
import crypto from 'node:crypto';
import fs from 'node:fs';
import zlib from 'node:zlib';

const CONTEXT = Buffer.from('forgesworn-forge statement v1', 'utf8');
const dir = process.env.SUITE_DIR;

function tarEntry(name, bodyBuf, flag = '0') {
  const h = Buffer.alloc(512, 0);
  h.write(name, 0, 'utf8');
  h.write('0000644\0', 100, 'ascii');
  h.write('0000000\0', 108, 'ascii');
  h.write('0000000\0', 116, 'ascii');
  h.write(bodyBuf.length.toString(8).padStart(11, '0') + '\0', 124, 'ascii');
  h.write('14000000000\0', 136, 'ascii');
  h.fill(0x20, 148, 156);
  h[156] = flag.charCodeAt(0);
  h.write('ustar\0', 257, 'ascii');
  h.write('00', 263, 'ascii');
  let sum = 0;
  for (let i = 0; i < 512; i += 1) sum += h[i];
  h.write(sum.toString(8).padStart(6, '0') + '\0 ', 148, 'ascii');
  const pad = (512 - (bodyBuf.length % 512)) % 512;
  return Buffer.concat([h, bodyBuf, Buffer.alloc(pad, 0)]);
}

function makeTgz(entries) {
  const chunks = entries.map(([n, d, f]) => tarEntry(n, d, f));
  chunks.push(Buffer.alloc(1024, 0));
  return zlib.gzipSync(Buffer.concat(chunks));
}

function rawPubHex(publicKey) {
  const der = publicKey.export({ format: 'der', type: 'spki' });
  return der.subarray(der.length - 32).toString('hex');
}

const kp1 = crypto.generateKeyPairSync('slh-dsa-sha2-128s');
const kp2 = crypto.generateKeyPairSync('slh-dsa-sha2-128s');

const pkgJson = JSON.stringify({
  name: '@forgesworn/widget',
  version: '1.2.3',
  publishConfig: { provenance: true },
});
const goodTgz = makeTgz([['package/package.json', Buffer.from(pkgJson)]]);
const tgzPath = `${dir}/forgesworn-widget-1.2.3.tgz`;
fs.writeFileSync(tgzPath, goodTgz);

const noProvTgz = makeTgz([['package/package.json', Buffer.from(JSON.stringify({ name: '@forgesworn/widget', version: '1.2.3' }))]]);
const symlinkTgz = makeTgz([
  ['package/package.json', Buffer.from(pkgJson)],
  ['package/link', Buffer.alloc(0), '2'],
]);
const dupTgz = makeTgz([
  ['package/package.json', Buffer.from(pkgJson)],
  ['package/package.json', Buffer.from(pkgJson)],
]);
const travTgz = makeTgz([
  ['package/package.json', Buffer.from(pkgJson)],
  ['package/../evil', Buffer.from('x')],
]);
const wrongNameTgz = makeTgz([['package/package.json', Buffer.from(JSON.stringify({ name: '@forgesworn/other', version: '1.2.3', publishConfig: { provenance: true } }))]]);
const wrongVerTgz = makeTgz([['package/package.json', Buffer.from(JSON.stringify({ name: '@forgesworn/widget', version: '9.9.9', publishConfig: { provenance: true } }))]]);

const now = Math.floor(Date.now() / 1000);
const sha256 = crypto.createHash('sha256').update(goodTgz).digest('hex');
const sha512 = `sha512-${crypto.createHash('sha512').update(goodTgz).digest('base64')}`;

const baseContent = {
  type: 'npm-handover',
  name: '@forgesworn/widget',
  version: '1.2.3',
  'dist-tag': 'next',
  file: 'forgesworn-widget-1.2.3.tgz',
  size: goodTgz.length,
  sha256,
  sha512,
  github: 'forgesworn/widget',
  tag: 'v1.2.3',
  commit: 'a'.repeat(40),
  release: 'b'.repeat(64),
  'issued-at': now - 60,
  'expires-at': now + 3600,
};

function canonicalize(obj) {
  const out = {};
  for (const k of Object.keys(obj).sort()) out[k] = obj[k];
  return JSON.stringify(out);
}

function signRaw(content, privKey, tags) {
  return JSON.stringify({
    id: 'c'.repeat(64),
    pubkey: 'd'.repeat(64),
    created_at: now,
    kind: 7696,
    tags,
    content,
    sig: 'e'.repeat(128),
  });
}

function signEvent(obj, privKey, ctx = CONTEXT, extraTags = []) {
  const content = canonicalize(obj);
  const sig = crypto.sign(null, Buffer.from(content, 'utf8'), { key: privKey, context: ctx });
  return signRaw(content, privKey, [['algo', 'secp256k1'], ['pq-sig', 'slh-dsa-sha2-128s', sig.toString('hex')], ...extraTags]);
}

for (const [label, buf] of [
  ['noprov', noProvTgz],
  ['symlink', symlinkTgz],
  ['dup', dupTgz],
  ['trav', travTgz],
  ['wrongname', wrongNameTgz],
  ['wrongver', wrongVerTgz],
]) {
  fs.writeFileSync(`${dir}/${label}.tgz`, buf);
  fs.writeFileSync(`${dir}/${label}.json`, signEvent({
    ...baseContent,
    size: buf.length,
    sha256: crypto.createHash('sha256').update(buf).digest('hex'),
    sha512: `sha512-${crypto.createHash('sha512').update(buf).digest('base64')}`,
  }, kp1.privateKey));
}

fs.writeFileSync(`${dir}/key1.hex`, rawPubHex(kp1.publicKey));
fs.writeFileSync(`${dir}/key2.hex`, rawPubHex(kp2.publicKey));
fs.writeFileSync(`${dir}/sha512.txt`, sha512);
fs.writeFileSync(`${dir}/good.json`, signEvent(baseContent, kp1.privateKey));
fs.writeFileSync(`${dir}/wrong-ctx.json`, signEvent(baseContent, kp1.privateKey, Buffer.from('other-context')));
fs.writeFileSync(`${dir}/expired.json`, signEvent({ ...baseContent, 'issued-at': now - 7200, 'expires-at': now - 60 }, kp1.privateKey));
fs.writeFileSync(`${dir}/future.json`, signEvent({ ...baseContent, 'issued-at': now + 600, 'expires-at': now + 4200 }, kp1.privateKey));
fs.writeFileSync(`${dir}/long-ttl.json`, signEvent({ ...baseContent, 'expires-at': now - 60 + 86401 }, kp1.privateKey));
fs.writeFileSync(`${dir}/release-type.json`, signEvent({ ...baseContent, type: 'release' }, kp1.privateKey));
fs.writeFileSync(`${dir}/yank-type.json`, signEvent({ ...baseContent, type: 'yank' }, kp1.privateKey));
const missing = { ...baseContent };
delete missing['dist-tag'];
fs.writeFileSync(`${dir}/missing-field.json`, signEvent(missing, kp1.privateKey));
fs.writeFileSync(`${dir}/extra-field.json`, signEvent({ ...baseContent, extra: 1 }, kp1.privateKey));

const dupContent = `{"dist-tag":"next",${canonicalize(baseContent).slice(1)}`;
const dupSig = crypto.sign(null, Buffer.from(dupContent, 'utf8'), { key: kp1.privateKey, context: CONTEXT });
fs.writeFileSync(
  `${dir}/dup-key.json`,
  signRaw(dupContent, kp1.privateKey, [['algo', 'secp256k1'], ['pq-sig', 'slh-dsa-sha2-128s', dupSig.toString('hex')]]),
);

const nonCanonContent = JSON.stringify(baseContent); // insertion order, not sorted keys
const nonCanonSig = crypto.sign(null, Buffer.from(nonCanonContent, 'utf8'), { key: kp1.privateKey, context: CONTEXT });
fs.writeFileSync(
  `${dir}/noncanonical.json`,
  signRaw(nonCanonContent, kp1.privateKey, [['algo', 'secp256k1'], ['pq-sig', 'slh-dsa-sha2-128s', nonCanonSig.toString('hex')]]),
);

fs.writeFileSync(`${dir}/zero-pq.json`, signRaw(canonicalize(baseContent), kp1.privateKey, [['algo', 'secp256k1']]));
const pq1 = crypto.sign(null, Buffer.from(canonicalize(baseContent), 'utf8'), { key: kp1.privateKey, context: CONTEXT });
fs.writeFileSync(
  `${dir}/two-pq.json`,
  signRaw(canonicalize(baseContent), kp1.privateKey, [
    ['algo', 'secp256k1'],
    ['pq-sig', 'slh-dsa-sha2-128s', pq1.toString('hex')],
    ['pq-sig', 'slh-dsa-sha2-128s', pq1.toString('hex')],
  ]),
);

// Tamper 1 byte in signature hex while preserving length.
const parsedGood = JSON.parse(fs.readFileSync(`${dir}/good.json`, 'utf8'));
const hex = parsedGood.tags[1][2];
parsedGood.tags[1][2] = (hex[0] === '0' ? '1' : '0') + hex.slice(1);
fs.writeFileSync(`${dir}/bad-sig.json`, JSON.stringify(parsedGood));
GEN
}

teardown_file() {
  if [[ -n "${SUITE_DIR:-}" && -d "$SUITE_DIR" ]]; then
    rm -rf "$SUITE_DIR"
  fi
}

setup() {
  setup_fixture
  unset NPM_TOKEN NODE_AUTH_TOKEN NPM_CONFIG_PROVENANCE NPM_CONFIG_USERCONFIG

  bin_dir="$FIXTURE_DIR/bin"
  mkdir -p "$bin_dir"
  cat > "$bin_dir/npm" <<'NPM'
#!/usr/bin/env bash
{
  printf 'NPM_CALL:'
  for arg in "$@"; do printf ' %s' "$arg"; done
  printf '\n'
} >> "$NPM_LOG"

case "${1:-}" in
  view)
    if [[ -n "${NPM_VIEW_INTEGRITY:-}" ]]; then
      printf '%s\n' "$NPM_VIEW_INTEGRITY"
      exit 0
    fi
    if [[ -n "${NPM_VIEW_ERROR:-}" ]]; then
      printf '%s\n' "$NPM_VIEW_ERROR" >&2
      exit 1
    fi
    printf 'npm ERR! code E404\n' >&2
    exit 1
    ;;
  publish)
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
NPM
  chmod +x "$bin_dir/npm"

  export NPM_LOG="$FIXTURE_DIR/npm.log"
  : > "$NPM_LOG"
  export PATH="$bin_dir:$PATH"

  export HANDOVER_FILE="$SUITE_DIR/good.json"
  export TARBALL_FILE="$SUITE_DIR/forgesworn-widget-1.2.3.tgz"
  export RELEASE_KEY="$(cat "$SUITE_DIR/key1.hex")"
  export EXPECTED_GITHUB="forgesworn/widget"
  export EXPECTED_TAG="v1.2.3"
  export EXPECTED_COMMIT="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
}

teardown() {
  teardown_fixture
  unset HANDOVER_FILE TARBALL_FILE RELEASE_KEY EXPECTED_GITHUB EXPECTED_TAG EXPECTED_COMMIT DRY_RUN
  unset NPM_LOG NPM_VIEW_INTEGRITY NPM_VIEW_ERROR NPM_TOKEN NODE_AUTH_TOKEN NPM_CONFIG_PROVENANCE NPM_CONFIG_USERCONFIG
}

@test "publishes valid signed handover with --ignore-scripts, --registry, and signed dist-tag" {
  run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SLH-DSA only"* ]]
  grep -qF "NPM_CALL: view --registry https://registry.npmjs.org @forgesworn/widget@1.2.3 dist.integrity" "$NPM_LOG"
  grep -qF "NPM_CALL: publish --dry-run --ignore-scripts --tag next --access public --registry https://registry.npmjs.org $TARBALL_FILE" "$NPM_LOG"
  grep -qF "NPM_CALL: publish --ignore-scripts --tag next --access public --registry https://registry.npmjs.org $TARBALL_FILE" "$NPM_LOG"
}

@test "passes custom REGISTRY_URL via --registry to npm view and npm publish" {
  REGISTRY_URL="https://registry.example.test" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -eq 0 ]
  grep -qF "NPM_CALL: view --registry https://registry.example.test @forgesworn/widget@1.2.3 dist.integrity" "$NPM_LOG"
  grep -qF "NPM_CALL: publish --dry-run --ignore-scripts --tag next --access public --registry https://registry.example.test $TARBALL_FILE" "$NPM_LOG"
  grep -qF "NPM_CALL: publish --ignore-scripts --tag next --access public --registry https://registry.example.test $TARBALL_FILE" "$NPM_LOG"
}

@test "DRY_RUN=1 stops after dry-run without real publish" {
  DRY_RUN=1 run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -eq 0 ]
  grep -qF "NPM_CALL: publish --dry-run --ignore-scripts --tag next --access public --registry https://registry.npmjs.org $TARBALL_FILE" "$NPM_LOG"
  ! grep -qE "^NPM_CALL: publish --ignore-scripts" "$NPM_LOG"
}

@test "--resolve-file returns signed filename even if expired, and refuses wrong target" {
  HANDOVER_FILE="$SUITE_DIR/expired.json" run node "$ACTION_ROOT/steps/handover/verify-handover.mjs" --resolve-file
  [ "$status" -eq 0 ]
  [[ "$output" == *"file=forgesworn-widget-1.2.3.tgz"* ]]

  EXPECTED_GITHUB="other/repo" run node "$ACTION_ROOT/steps/handover/verify-handover.mjs" --resolve-file
  [ "$status" -ne 0 ]
  [[ "$output" == *"github mismatch"* ]]
}

@test "expired handover succeeds idempotently when registry sha512 matches" {
  HANDOVER_FILE="$SUITE_DIR/expired.json"
  NPM_VIEW_INTEGRITY="$(cat "$SUITE_DIR/sha512.txt")"
  export NPM_VIEW_INTEGRITY
  run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -eq 0 ]
  ! grep -q "^NPM_CALL: publish" "$NPM_LOG"
}

@test "expired handover fails when registry sha512 differs or registry returns E404" {
  HANDOVER_FILE="$SUITE_DIR/expired.json"
  NPM_VIEW_INTEGRITY="sha512-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="
  export NPM_VIEW_INTEGRITY
  run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not match signed handover tarball"* ]]

  unset NPM_VIEW_INTEGRITY
  run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"handover has expired"* ]]
}

@test "fails closed on non-404 npm view error" {
  NPM_VIEW_ERROR="npm error code E503 Service Unavailable"
  export NPM_VIEW_ERROR
  run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot confirm registry state"* ]]
}

@test "refuses altered tarball, bad signature, wrong key, zero/two pq-sig tags, and wrong context" {
  cp "$TARBALL_FILE" "$FIXTURE_DIR/tampered.tgz"
  printf 'x' >> "$FIXTURE_DIR/tampered.tgz"
  TARBALL_FILE="$FIXTURE_DIR/tampered.tgz" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"tarball size mismatch"* ]]

  TARBALL_FILE="$SUITE_DIR/forgesworn-widget-1.2.3.tgz"
  HANDOVER_FILE="$SUITE_DIR/bad-sig.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"SLH-DSA-SHA2-128s signature verification failed"* ]]

  HANDOVER_FILE="$SUITE_DIR/zero-pq.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"exactly one pq-sig tag"* ]]

  HANDOVER_FILE="$SUITE_DIR/two-pq.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"exactly one pq-sig tag"* ]]

  HANDOVER_FILE="$SUITE_DIR/good.json"
  RELEASE_KEY="$(cat "$SUITE_DIR/key2.hex")" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"SLH-DSA-SHA2-128s signature verification failed"* ]]

  RELEASE_KEY="$(cat "$SUITE_DIR/key1.hex")"
  HANDOVER_FILE="$SUITE_DIR/wrong-ctx.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"SLH-DSA-SHA2-128s signature verification failed"* ]]
}

@test "refuses duplicate JSON keys and non-canonical handover content" {
  HANDOVER_FILE="$SUITE_DIR/dup-key.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"canonical JSON without duplicate keys"* ]]

  HANDOVER_FILE="$SUITE_DIR/noncanonical.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"canonical JSON without duplicate keys"* ]]
}

@test "treats expires-at == now as expired" {
  HANDOVER_FILE="$SUITE_DIR/good.json" run node -e '
    const st = JSON.parse(JSON.parse(require("node:fs").readFileSync(process.env.HANDOVER_FILE, "utf8")).content);
    Date.now = () => st["expires-at"] * 1000;
    import(process.env.ACTION_ROOT + "/steps/handover/verify-handover.mjs");
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"expired=1"* ]]
}

@test "refuses non-handover types, missing/extra fields, future issue time, and >24h TTL" {
  HANDOVER_FILE="$SUITE_DIR/release-type.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"expected type npm-handover"* ]]

  HANDOVER_FILE="$SUITE_DIR/yank-type.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"expected type npm-handover"* ]]

  HANDOVER_FILE="$SUITE_DIR/missing-field.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"canonical 14-field schema"* ]]

  HANDOVER_FILE="$SUITE_DIR/extra-field.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"canonical 14-field schema"* ]]

  HANDOVER_FILE="$SUITE_DIR/future.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"issued-at is in the future"* ]]

  HANDOVER_FILE="$SUITE_DIR/long-ttl.json" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid handover lifetime"* ]]
}

@test "refuses mismatched github, tag, commit, name, or version" {
  EXPECTED_GITHUB="forgesworn/other" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"github mismatch"* ]]

  EXPECTED_GITHUB="forgesworn/widget"
  EXPECTED_TAG="v9.9.9" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"tag mismatch"* ]]

  EXPECTED_TAG="v1.2.3"
  EXPECTED_COMMIT="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"commit mismatch"* ]]
}

@test "refuses missing provenance, symlinks, duplicate entries, traversal, and name/version mismatch even when validly signed" {
  HANDOVER_FILE="$SUITE_DIR/noprov.json" TARBALL_FILE="$SUITE_DIR/noprov.tgz" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"publishConfig.provenance"* ]]

  HANDOVER_FILE="$SUITE_DIR/symlink.json" TARBALL_FILE="$SUITE_DIR/symlink.tgz" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"unsupported tar typeflag"* ]]

  HANDOVER_FILE="$SUITE_DIR/dup.json" TARBALL_FILE="$SUITE_DIR/dup.tgz" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"duplicate tar entry"* ]]

  HANDOVER_FILE="$SUITE_DIR/trav.json" TARBALL_FILE="$SUITE_DIR/trav.tgz" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid tar file path"* ]]

  HANDOVER_FILE="$SUITE_DIR/wrongname.json" TARBALL_FILE="$SUITE_DIR/wrongname.tgz" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"name or version mismatch"* ]]

  HANDOVER_FILE="$SUITE_DIR/wrongver.json" TARBALL_FILE="$SUITE_DIR/wrongver.tgz" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"name or version mismatch"* ]]
}

@test "accepts setup-node placeholder and refuses real tokens in env or .npmrc" {
  NODE_AUTH_TOKEN='XXXXX-XXXXX-XXXXX-XXXXX'
  export NODE_AUTH_TOKEN
  printf '//registry.npmjs.org/:_authToken=${NODE_AUTH_TOKEN}\n' > .npmrc
  run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -eq 0 ]

  NPM_TOKEN="npm_secret" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"NPM_TOKEN is set"* ]]

  NODE_AUTH_TOKEN="npm_real" run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"NODE_AUTH_TOKEN is set"* ]]

  unset NODE_AUTH_TOKEN
  printf '//registry.npmjs.org/:_authToken=npm_secret\n' > .npmrc
  run "$ACTION_ROOT/steps/handover/publish-handover.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"npm auth material"* ]]
}
