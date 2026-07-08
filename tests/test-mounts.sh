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

echo
echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
