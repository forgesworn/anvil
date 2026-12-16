#!/usr/bin/env bats

# Tests for steps/record-tarball.sh — packs the release artefact and
# writes a meta file containing filename, size, sha256, sha512 integrity.

load helpers

setup() {
  setup_fixture
  export TARBALL_META_DIR="$FIXTURE_DIR/meta"
  # Keep RUNNER_TEMP unset so the script honours our explicit override
  # rather than the runner default.
  unset RUNNER_TEMP
  # Tests run in a temp dir that has no git checkout, so the script
  # cannot derive SOURCE_DATE_EPOCH from git. Pin a fixed value so
  # mtime normalisation has something deterministic to use.
  export SOURCE_DATE_EPOCH=1700000000
}

teardown() {
  teardown_fixture
  unset TARBALL_META_DIR
  unset SOURCE_DATE_EPOCH
}

@test "record-tarball: writes meta file with hashes for a minimal package" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  write_package_json '{"name":"test-pkg","version":"1.0.0","files":["index.js"]}'
  write_file "index.js" "module.exports = 42;"

  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 0 ]

  meta="$TARBALL_META_DIR/tarball.meta"
  [ -f "$meta" ]

  # All required keys must be present, with sane formats.
  grep -q '^filename=' "$meta"
  grep -q '^path=' "$meta"
  grep -q '^size=' "$meta"
  grep -qE '^sha256=[0-9a-f]{64}$' "$meta"
  grep -q '^integrity=sha512-' "$meta"

  # The recorded tarball must actually exist on disk.
  recorded_path="$(grep '^path=' "$meta" | cut -d= -f2-)"
  [ -f "$recorded_path" ]
}

@test "record-tarball: fails when package.json is missing" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"package.json not found"* ]]
}

@test "record-tarball: honours an alternative TARBALL_META_DIR" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  write_package_json '{"name":"test-pkg","version":"1.2.3","files":["index.js"]}'
  write_file "index.js" "module.exports = 1;"

  export TARBALL_META_DIR="$FIXTURE_DIR/custom-meta"
  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 0 ]
  [ -f "$FIXTURE_DIR/custom-meta/tarball.meta" ]
}

@test "record-tarball: filename matches the package name and version" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  write_package_json '{"name":"test-pkg","version":"1.4.2","files":["index.js"]}'
  write_file "index.js" "module.exports = {};"

  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 0 ]

  meta="$TARBALL_META_DIR/tarball.meta"
  filename="$(grep '^filename=' "$meta" | cut -d= -f2-)"
  [[ "$filename" == "test-pkg-1.4.2.tgz" ]]
}

@test "record-tarball: two consecutive packs of the same fixture produce the same sha256" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  write_package_json '{"name":"repro-pkg","version":"1.0.0","files":["index.js"]}'
  write_file "index.js" "module.exports = 'reproducible';"

  # First pack into meta-a
  export TARBALL_META_DIR="$FIXTURE_DIR/meta-a"
  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 0 ]
  sha_a="$(grep '^sha256=' "$FIXTURE_DIR/meta-a/tarball.meta" | cut -d= -f2-)"

  # Second pack into meta-b, same SOURCE_DATE_EPOCH
  export TARBALL_META_DIR="$FIXTURE_DIR/meta-b"
  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 0 ]
  sha_b="$(grep '^sha256=' "$FIXTURE_DIR/meta-b/tarball.meta" | cut -d= -f2-)"

  # Both packs of identical content with identical mtimes must hash equal.
  [ -n "$sha_a" ]
  [ -n "$sha_b" ]
  [ "$sha_a" = "$sha_b" ]
}

@test "record-tarball: rejects path-traversal filename from a rogue pack lifecycle" {
  command -v jq >/dev/null 2>&1 || skip "jq not available"

  # Shim npm so `npm pack --json` emits a malicious trailing JSON whose
  # .filename attempts path traversal. jq's `-s | .[-1]` selects the
  # last top-level value, simulating a `postpack` script that interposes
  # after npm's real output.
  bin_dir="$FIXTURE_DIR/bin"
  mkdir -p "$bin_dir"
  cat > "$bin_dir/npm" <<'NPM'
#!/usr/bin/env bash
if [[ "${1:-}" == "pack" ]]; then
  cat <<'JSON'
[{"filename":"legit-1.0.0.tgz","integrity":"sha512-OK","size":1,"unpackedSize":1}]
[{"filename":"../../etc/passwd","integrity":"sha512-EVIL","size":1,"unpackedSize":1}]
JSON
  exit 0
fi
exit 0
NPM
  chmod +x "$bin_dir/npm"
  export PATH="$bin_dir:$PATH"

  write_package_json '{"name":"test-pkg","version":"1.0.0","files":["index.js"]}'
  write_file "index.js" "x"

  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"suspicious tarball filename"* ]]
}

@test "record-tarball: rejects filename containing newline or equals sign" {
  command -v jq >/dev/null 2>&1 || skip "jq not available"

  # A filename with `=` would corrupt the key=value meta file; a newline
  # would inject extra lines. Both must be refused before the meta file
  # is written.
  bin_dir="$FIXTURE_DIR/bin"
  mkdir -p "$bin_dir"
  cat > "$bin_dir/npm" <<'NPM'
#!/usr/bin/env bash
if [[ "${1:-}" == "pack" ]]; then
  printf '[{"filename":"evil=1.0.0.tgz","integrity":"sha512-X","size":1,"unpackedSize":1}]\n'
  exit 0
fi
exit 0
NPM
  chmod +x "$bin_dir/npm"
  export PATH="$bin_dir:$PATH"

  write_package_json '{"name":"test-pkg","version":"1.0.0","files":["index.js"]}'
  write_file "index.js" "x"

  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"suspicious tarball filename"* ]]
}

@test "record-tarball: fails when SOURCE_DATE_EPOCH is unset and no git is available" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  write_package_json '{"name":"test-pkg","version":"1.0.0","files":["index.js"]}'
  write_file "index.js" "module.exports = 1;"

  unset SOURCE_DATE_EPOCH
  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SOURCE_DATE_EPOCH"* ]]
}

@test "record-tarball: packs the subpackage that PACKAGE_JSON points at" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  # A root package that would pack as root-1.0.0.tgz, and a subpackage
  # carrying different content. The recorded filename proves which
  # directory npm pack ran in.
  write_package_json '{"name":"root-pkg","version":"1.0.0","files":["index.js"]}'
  write_file "index.js" "module.exports = 1;"
  write_file "sub/package.json" '{"name":"sub-pkg","version":"2.0.0","files":["index.js"]}'
  write_file "sub/index.js" "module.exports = 2;"

  export PACKAGE_JSON="sub/package.json"
  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 0 ]

  meta="$TARBALL_META_DIR/tarball.meta"
  [ -f "$meta" ]
  grep -q '^filename=sub-pkg-2.0.0.tgz$' "$meta"
}

@test "record-tarball: fails when the subpackage directory is missing" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  write_package_json '{"name":"test-pkg","version":"1.0.0","files":["index.js"]}'
  write_file "index.js" "module.exports = 1;"

  export PACKAGE_JSON="missing/package.json"
  run "$ACTION_ROOT/steps/record-tarball.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
}
