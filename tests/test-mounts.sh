#!/bin/bash
# Tests for localdev-mounts.sh mount collection (CLI, LOCALDEV_MOUNTS, .localdev-mounts.toml).
# Runs each case in a subshell because hard-fail paths call exit. No podman required.
#
# Usage: tests/test-mounts.sh   (run from anywhere; paths are resolved here)

set -u

LIB="$(cd "$(dirname "$0")/.." && pwd)/localdev-mounts.sh"
if [[ ! -f "$LIB" ]]; then
  echo "cannot find library at $LIB" >&2
  exit 1
fi

PASS=0
FAIL=0

# Fixture layout:
#   BASE/proj          workspace (cwd), container path /proj
#   BASE/sibling       sibling dir
#   BASE/shared/docs   nested dir
#   BASE/x/dup         same basename as BASE/y/dup (for collision tests)
#   BASE/y/dup
BASE=$(mktemp -d)
trap 'rm -rf "$BASE"' EXIT
mkdir -p "$BASE/proj" "$BASE/sibling" "$BASE/shared/docs" "$BASE/x/dup" "$BASE/y/dup"
WORK="$BASE/proj"

# collect <toml-content> [cli args...] -> runs collect_mounts in WORK, echoes the
# resulting VOLUME_MOUNTS (one "-v" and one spec per line), returns its exit code.
collect() {
  local toml="$1"
  shift
  if [[ -n "$toml" ]]; then
    printf '%s' "$toml" > "$WORK/.localdev-mounts.toml"
  else
    rm -f "$WORK/.localdev-mounts.toml"
  fi
  ( cd "$WORK" && DIR_NAME=proj LOCALDEV_MOUNTS="${LDM:-}" bash -c '
      source "'"$LIB"'"
      collect_mounts "test" "$DIR_NAME" "$@"
      printf "MOUNT %s\n" "${VOLUME_MOUNTS[@]}"
    ' bash "$@" 2>/dev/null )
}

# collect_ca <host-anchor-dir> -> echoes one "CA <arg>" line per podman argument the
# trust-anchor passthrough contributes, and nothing at all when it stays off. Runs in
# a fresh subshell per case because HOST_CA_ANCHOR_DIR is read when the library is
# sourced. collect_mounts runs first because it initializes MOUNTS_CONTENT.
collect_ca() {
  rm -f "$WORK/.localdev-mounts.toml"
  ( cd "$WORK" && HOST_CA_ANCHOR_DIR="$1" bash -c '
      source "'"$LIB"'"
      collect_mounts "test" "proj"
      collect_host_ca_mount
      ca_args=("${CA_CERT_MOUNT[@]}" "${CA_CERT_ENV[@]}")
      if [[ ${#ca_args[@]} -gt 0 ]]; then
        printf "CA %s\n" "${ca_args[@]}"
      fi
    ' bash 2>/dev/null )
}

expect_ok() {
  local name="$1"; shift
  local out rc
  out=$(collect "$@"); rc=$?
  if [[ $rc -eq 0 ]]; then
    echo "ok   - $name"; ((PASS++)); LAST_OUT="$out"
  else
    echo "FAIL - $name (expected success, got exit $rc)"; ((FAIL++)); LAST_OUT="$out"
  fi
}

expect_fail() {
  local name="$1"; shift
  local out rc
  out=$(collect "$@"); rc=$?
  if [[ $rc -ne 0 ]]; then
    echo "ok   - $name"; ((PASS++))
  else
    echo "FAIL - $name (expected failure, got success)"; ((FAIL++))
  fi
}

assert_contains() {
  local name="$1" needle="$2"
  if grep -qF -- "$needle" <<< "$LAST_OUT"; then
    echo "ok   - $name"; ((PASS++))
  else
    echo "FAIL - $name (missing '$needle')"; echo "$LAST_OUT" | sed 's/^/       /'; ((FAIL++))
  fi
}

assert_empty() {
  local name="$1"
  if [[ -z "$LAST_OUT" ]]; then
    echo "ok   - $name"; ((PASS++))
  else
    echo "FAIL - $name (expected no output)"; echo "$LAST_OUT" | sed 's/^/       /'; ((FAIL++))
  fi
}

DOCS_REAL=$(realpath "$BASE/shared/docs")
SIB_REAL=$(realpath "$BASE/sibling")

# --- happy path -------------------------------------------------------------
expect_ok "valid file: abs dest ro + & rw + relative-dest climbing out" '[read-only]
"../shared/docs" = "/external/docs"

[read-write]
"../sibling" = "&"
'
assert_contains "  ro abs dest mounted"        "${DOCS_REAL}:/external/docs:ro"
assert_contains "  & mirrors sibling to /sibling" "${SIB_REAL}:/sibling:rw"

expect_ok "relative dest climbing out of workspace" '[read-only]
"../sibling" = "../mnt/sib"
'
assert_contains "  relative dest -> /mnt/sib" "${SIB_REAL}:/mnt/sib:ro"

expect_ok "no mount file present" ""

# --- structural / semantic failures ----------------------------------------
expect_fail "malformed TOML" 'this is not = = toml'
expect_fail "unexpected section" '[read-write-maybe]
"../sibling" = "/external/s"
'
expect_fail "& with absolute source" '[read-only]
"/etc" = "&"
'
expect_fail "device path source" '[read-only]
"/dev/ttyUSB0" = "/external/tty"
'
expect_fail "same source in both sections" '[read-only]
"../sibling" = "/external/a"
[read-write]
"../sibling" = "/external/b"
'
expect_fail "source resolves inside workspace" '[read-only]
"./inside" = "&"
'
expect_fail "source escapes container root" '[read-only]
"../../../../elsewhere" = "&"
'
expect_fail "missing source directory" '[read-only]
"../does-not-exist" = "/external/x"
'
expect_fail "non-string destination" '[read-only]
"../sibling" = 42
'

# --- collisions -------------------------------------------------------------
expect_fail "duplicate target within file" '[read-only]
"../shared/docs" = "/external/dup"
"../sibling" = "/external/dup"
'
expect_fail "target collides with reserved managed mount" '[read-only]
"../sibling" = "/home/developer/.claude"
'
expect_fail "target collides with workspace" '[read-only]
"../sibling" = "/proj"
'

# --- cross-source collisions ------------------------------------------------
expect_fail "CLI vs CLI same basename collision" "" -ro "$BASE/x/dup" -ro "$BASE/y/dup"
expect_fail "CLI vs file target collision" '[read-only]
"../shared/docs" = "/external/dup"
' -ro "$BASE/x/dup"

LDM="rw:$BASE/y/dup" expect_fail "env vs file target collision" '[read-only]
"../shared/docs" = "/external/dup"
'
unset LDM

# --- backward compatibility: CLI still works on its own ---------------------
expect_ok "CLI read-only mount still works" "" -ro "$BASE/sibling"
assert_contains "  CLI mount at /external/sibling" "${SIB_REAL}:/external/sibling:ro"

# --- host CA trust-anchor passthrough ---------------------------------------
# Paths are asserted verbatim: collect_host_ca_mount mounts HOST_CA_ANCHOR_DIR as
# given rather than resolving it, unlike the user-supplied mount paths above.
mkdir -p "$BASE/ca-empty" "$BASE/ca-anchors" "$BASE/ca-nested/extra"
: > "$BASE/ca-anchors/corp-root.crt"
: > "$BASE/ca-nested/extra/corp-root.crt"

LAST_OUT=$(collect_ca "$BASE/ca-anchors")
assert_contains "anchor dir mounted read-only over the image anchor dir" \
  "CA ${BASE}/ca-anchors:/usr/local/share/ca-certificates:ro"
assert_contains "  entrypoint told to rebuild the bundle" "CA REFRESH_CA_CERTS=1"
assert_contains "  Node/Bun runtimes pointed at the rebuilt bundle" \
  "CA NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt"

LAST_OUT=$(collect_ca "$BASE/ca-nested")
assert_contains "anchor in a subdirectory is detected" \
  "CA ${BASE}/ca-nested:/usr/local/share/ca-certificates:ro"

LAST_OUT=$(collect_ca "$BASE/ca-empty")
assert_empty "empty anchor dir leaves the passthrough off"

LAST_OUT=$(collect_ca "$BASE/ca-absent")
assert_empty "missing anchor dir leaves the passthrough off"

expect_fail "target collides with reserved CA anchor dir" '[read-only]
"../sibling" = "/usr/local/share/ca-certificates"
'

echo
echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
