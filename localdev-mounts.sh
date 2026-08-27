#!/bin/bash
# localdev-mounts.sh - shared mount-collection logic for the localdev launchers.
#
# Sourced by localdev, localdevnet, and localfull. The single entry point
# collect_mounts() populates these globals, which the launcher then passes to
# podman:
#
#   VOLUME_MOUNTS   array of "-v host:container:mode" arguments
#   DEVICE_MOUNTS   array of "--device path" arguments
#   MOUNTS_CONTENT  the in-container ~/mounts map (printf %b string)
#   MOUNT_ERRORS    count of non-fatal skipped mounts (CLI/env only)
#
# collect_host_ca_mount() is a second, independent entry point that populates
# CA_CERT_MOUNT and CA_CERT_ENV for the host trust-anchor passthrough. It must be
# called after collect_mounts(), which initializes MOUNTS_CONTENT.
#
# Mounts come from three sources, applied as a union: CLI arguments, the
# LOCALDEV_MOUNTS environment variable, and a .localdev-mounts.toml file in the
# launch directory. Every mount claims one container-side target; two mounts
# resolving to the same target is always fatal.

MOUNT_FILE_NAME=".localdev-mounts.toml"

# Container paths the launchers manage themselves. A user mount may not target
# any of these (nor the workspace, which is reserved dynamically). Reserving the
# full set unconditionally keeps the rule identical across all three launchers,
# even when a given launcher does not mount every one.
RESERVED_TARGETS=(
  /home/developer/.claude
  /home/developer/.opencode
  /home/developer/.pi
  /home/developer/pi-agent
  /home/developer/.omp
  /home/developer/.kit
  /home/developer/.kit.yml
  /home/developer/.goprojdex
  /home/developer/bin
  /home/developer/.npm
  /home/developer/.ssh
  /home/developer/mounts
  /home/developer/dotfiles
  /ssh-agent
  /external/dotfiles
  /usr/local/share/ca-certificates
)

declare -A USED_TARGETS

# register_target claims a container-side target for a source, aborting the
# launch if it is already claimed. Collisions are unrecoverable: two host
# directories cannot occupy the same container path.
register_target() {
  local target="$1"
  local desc="$2"
  if [[ -n "${USED_TARGETS[$target]:-}" ]]; then
    echo "Error: mount target collision on '$target'" >&2
    echo "       requested by:     $desc" >&2
    echo "       already used by:  ${USED_TARGETS[$target]}" >&2
    exit 1
  fi
  USED_TARGETS["$target"]="$desc"
}

add_device_mount() {
  local path="$1"
  if [[ ! -e "$path" ]]; then
    echo "Warning: Skipping non-existent device '$path'" >&2
    return 1
  fi
  if [[ ! -c "$path" && ! -b "$path" ]]; then
    echo "Warning: '$path' is not a device file (not char or block device)" >&2
    return 1
  fi
  if [[ ! -r "$path" ]]; then
    echo "Warning: Skipping unreadable device '$path' (permission denied)" >&2
    ((MOUNT_ERRORS++))
    return 1
  fi
  DEVICE_MOUNTS+=("--device" "$path")
  echo "Device passthrough:    $path" >&2
}

resolve_path() {
  local path="$1"
  if [[ ! "$path" = /* ]]; then
    path="$(cd "$(dirname "$path")" 2>/dev/null && pwd)/$(basename "$path")"
    if [[ $? -ne 0 ]]; then
      echo "Warning: Cannot resolve path '$1'" >&2
      return 1
    fi
  fi
  if [[ ! -d "$path" ]]; then
    echo "Warning: Skipping non-existent directory '$path'" >&2
    return 1
  fi
  if command -v realpath >/dev/null 2>&1; then
    path=$(realpath "$path" 2>/dev/null) || path=$(python3 -c "import os; print(os.path.realpath('$path'))" 2>/dev/null)
  else
    path=$(python3 -c "import os; print(os.path.realpath('$path'))" 2>/dev/null)
  fi
  if [[ -z "$path" ]]; then
    echo "Warning: Cannot normalize path '$1'" >&2
    return 1
  fi
  echo "$path"
}

add_ro_mount() {
  local path
  path=$(resolve_path "$1") || return 1
  if [[ ! -r "$path" ]]; then
    echo "Warning: Skipping unreadable directory '$path' (permission denied)" >&2
    ((MOUNT_ERRORS++))
    return 1
  fi
  local dir_name
  dir_name=$(basename "$path")
  local target="/external/${dir_name}"
  register_target "$target" "CLI/env read-only mount of $path"
  VOLUME_MOUNTS+=("-v" "${path}:${target}:ro")
  echo "Mounting (read-only):  $path -> ${target}" >&2
  MOUNTS_CONTENT+="$path -> ${target} (read-only)\n"
}

add_rw_mount() {
  local path
  path=$(resolve_path "$1") || return 1
  if [[ ! -r "$path" ]]; then
    echo "Warning: Skipping unreadable directory '$path' (permission denied)" >&2
    ((MOUNT_ERRORS++))
    return 1
  fi
  local dir_name
  dir_name=$(basename "$path")
  local target="/external/${dir_name}"
  register_target "$target" "CLI/env read-write mount of $path"
  VOLUME_MOUNTS+=("-v" "${path}:${target}:rw")
  echo "Mounting (read-write): $path -> ${target}" >&2
  MOUNTS_CONTENT+="$path -> ${target} (read-write)\n"
}

# _process_cli_mounts parses the launcher's positional arguments.
# Flags: -rw <path> mounts read-write, -ro <path> or bare <path> mounts read-only.
# /dev/* paths are always treated as device passthroughs regardless of flag.
_process_cli_mounts() {
  local args=("$@")
  local i=0
  while [[ $i -lt ${#args[@]} ]]; do
    local arg="${args[$i]}"
    if [[ "$arg" == "-rw" || "$arg" == "-ro" ]]; then
      ((i++))
      if [[ $i -ge ${#args[@]} ]]; then
        echo "Error: $arg requires a path argument" >&2
        exit 1
      fi
      local next="${args[$i]}"
      if [[ "$next" == /dev/* ]]; then
        add_device_mount "$next"
      elif [[ "$arg" == "-rw" ]]; then
        add_rw_mount "$next"
      else
        add_ro_mount "$next"
      fi
    elif [[ "$arg" == /dev/* ]]; then
      add_device_mount "$arg"
    else
      add_ro_mount "$arg"
    fi
    ((i++))
  done
}

# _process_env_mounts parses the LOCALDEV_MOUNTS environment variable.
# Format: semicolon-separated entries. Prefix with rw: for read-write, ro: or no prefix for read-only.
# Example: export LOCALDEV_MOUNTS="rw:/path/to/writable;/path/to/readonly"
_process_env_mounts() {
  [[ -n "$LOCALDEV_MOUNTS" ]] || return 0
  local MOUNT_PATHS entry path
  IFS=';' read -ra MOUNT_PATHS <<< "$LOCALDEV_MOUNTS"
  for entry in "${MOUNT_PATHS[@]}"; do
    entry=$(echo "$entry" | xargs)
    [[ -z "$entry" ]] && continue
    if [[ "$entry" == rw:* ]]; then
      path="${entry#rw:}"
      if [[ "$path" == /dev/* ]]; then
        add_device_mount "$path"
      else
        add_rw_mount "$path"
      fi
    else
      path="${entry#ro:}"
      if [[ "$path" == /dev/* ]]; then
        add_device_mount "$path"
      else
        add_ro_mount "$path"
      fi
    fi
  done
}

# _resolve_file_src resolves and validates a mount-file source path, hard-failing
# (rather than warn-and-skip) since a broken predefined mount must stop the launch.
_resolve_file_src() {
  local raw="$1"
  local path
  path=$(resolve_path "$raw") || {
    echo "Error: mount file source not found or not a directory: '$raw'" >&2
    exit 1
  }
  if [[ ! -r "$path" ]]; then
    echo "Error: mount file source not readable: '$path'" >&2
    exit 1
  fi
  echo "$path"
}

_add_file_mount() {
  local mode="$1"
  local rawsrc="$2"
  local target="$3"
  local path
  path=$(_resolve_file_src "$rawsrc") || exit 1
  register_target "$target" "mount file entry ($rawsrc)"
  local label mode_flag
  if [[ "$mode" == "rw" ]]; then
    label="read-write"
    mode_flag="rw"
  else
    label="read-only"
    mode_flag="ro"
  fi
  VOLUME_MOUNTS+=("-v" "${path}:${target}:${mode_flag}")
  echo "Mounting (${label}): $path -> ${target}  [mount file]" >&2
  MOUNTS_CONTENT+="$path -> ${target} (${label})\n"
}

# _process_file_mounts parses .localdev-mounts.toml from the launch directory.
# Any problem in a present file is fatal. The TOML is parsed host-side by
# python3/tomllib, which emits validated "mode<TAB>src<TAB>container-dest" rows;
# bash then resolves each host source and claims each container target.
_process_file_mounts() {
  local workspace="$1"
  [[ -f "$MOUNT_FILE_NAME" ]] || return 0

  if ! command -v python3 >/dev/null 2>&1; then
    echo "Error: '$MOUNT_FILE_NAME' is present but python3 was not found to parse it." >&2
    exit 1
  fi

  local rows
  if ! rows=$(python3 - "$MOUNT_FILE_NAME" "$workspace" <<'PY'
import sys

try:
    import tomllib
except ModuleNotFoundError:
    sys.stderr.write(
        "Error: parsing %s needs Python 3.11+ (tomllib); this python3 is too old.\n"
        % sys.argv[1]
    )
    sys.exit(1)

path = sys.argv[1]
workspace = sys.argv[2]


def fail(msg):
    sys.stderr.write("Error in %s: %s\n" % (path, msg))
    sys.exit(1)


def normalize_absolute(p):
    parts = []
    for seg in p.split("/"):
        if seg in ("", "."):
            continue
        if seg == "..":
            if not parts:
                raise ValueError("escapes the container root")
            parts.pop()
        else:
            parts.append(seg)
    return "/" + "/".join(parts)


def resolve_against_workspace(rel):
    parts = [p for p in workspace.split("/") if p]
    for seg in rel.split("/"):
        if seg in ("", "."):
            continue
        if seg == "..":
            if not parts:
                raise ValueError("escapes the container root")
            parts.pop()
        else:
            parts.append(seg)
    return "/" + "/".join(parts)


try:
    with open(path, "rb") as handle:
        data = tomllib.load(handle)
except Exception as exc:
    fail("malformed TOML: %s" % exc)

SECTIONS = {"read-only": "ro", "read-write": "rw"}
unexpected = [key for key in data if key not in SECTIONS]
if unexpected:
    fail(
        "unexpected top-level section(s): %s (only [read-only] and [read-write] are allowed)"
        % ", ".join(sorted(unexpected))
    )

seen_sources = {}
rows = []
for section, mode in SECTIONS.items():
    table = data.get(section, {})
    if not isinstance(table, dict):
        fail('[%s] must contain "src" = "dest" entries' % section)
    for src, dest in table.items():
        if src in seen_sources:
            fail(
                "source %r appears in both [%s] and [%s]"
                % (src, seen_sources[src], section)
            )
        seen_sources[src] = section
        if not isinstance(dest, str):
            fail("destination for source %r must be a string" % src)
        if src.startswith("/dev/"):
            fail("source %r is a device path; the mount file is for folders only" % src)

        src_is_relative = not src.startswith("/")
        derived_from_workspace = False
        if dest == "&":
            if not src_is_relative:
                fail("'&' destination requires a relative source, but %r is absolute" % src)
            try:
                container = resolve_against_workspace(src)
            except ValueError:
                fail("source %r resolves above the container root" % src)
            derived_from_workspace = True
        elif dest.startswith("/"):
            try:
                container = normalize_absolute(dest)
            except ValueError:
                fail("destination %r escapes the container root" % dest)
        else:
            try:
                container = resolve_against_workspace(dest)
            except ValueError:
                fail("destination %r resolves above the container root" % dest)
            derived_from_workspace = True

        if not container or container == "/":
            fail("destination for source %r resolves to '/', which is not allowed" % src)

        if derived_from_workspace and (
            container == workspace or container.startswith(workspace + "/")
        ):
            fail(
                "source %r resolves inside the workspace (%s); use an explicit absolute destination"
                % (src, container)
            )

        rows.append("%s\t%s\t%s" % (mode, src, container))

sys.stdout.write("\n".join(rows))
if rows:
    sys.stdout.write("\n")
PY
  ); then
    echo "Error: '$MOUNT_FILE_NAME' is invalid; aborting launch." >&2
    exit 1
  fi

  local mode rawsrc dest
  while IFS=$'\t' read -r mode rawsrc dest; do
    [[ -z "$mode" ]] && continue
    _add_file_mount "$mode" "$rawsrc" "$dest"
  done <<< "$rows"
}

# Trust anchors the host administrator added on top of the distro bundle: a
# corporate TLS-inspection root, a VPN appliance CA, an internal CA. The images
# carry only their own stock bundle and nothing previously carried these across,
# so on such a host every HTTPS call inside the container failed certificate
# verification while the identical call on the host succeeded.
#
# HOST_CA_ANCHOR_DIR is overridable for hosts that keep anchors elsewhere, e.g.
# /etc/pki/ca-trust/source/anchors on RHEL-family systems.
HOST_CA_ANCHOR_DIR="${HOST_CA_ANCHOR_DIR:-/usr/local/share/ca-certificates}"
CONTAINER_CA_ANCHOR_DIR="/usr/local/share/ca-certificates"
CONTAINER_CA_BUNDLE="/etc/ssl/certs/ca-certificates.crt"

collect_host_ca_mount() {
  CA_CERT_MOUNT=()
  CA_CERT_ENV=()

  [[ -d "$HOST_CA_ANCHOR_DIR" && -r "$HOST_CA_ANCHOR_DIR" ]] || return 0

  # An empty anchor dir is the common case. Mounting it would only mask the image's
  # own (equally empty) dir and force a pointless bundle rebuild on every launch.
  # Search recursively and follow links because update-ca-certificates does.
  local first_anchor
  first_anchor=$(find -L "$HOST_CA_ANCHOR_DIR" -type f -name '*.crt' 2>/dev/null | head -n 1)
  [[ -n "$first_anchor" ]] || return 0

  CA_CERT_MOUNT=("-v" "${HOST_CA_ANCHOR_DIR}:${CONTAINER_CA_ANCHOR_DIR}:ro")
  # REFRESH_CA_CERTS tells the entrypoint to rebuild the system bundle from the
  # mounted anchors, which is what curl, git and the Go toolchain read.
  # NODE_EXTRA_CA_CERTS is needed separately: the Node and Bun runtimes behind
  # Claude Code and opencode verify against roots compiled into the binary and
  # never consult the system store.
  CA_CERT_ENV=("-e" "REFRESH_CA_CERTS=1" "-e" "NODE_EXTRA_CA_CERTS=${CONTAINER_CA_BUNDLE}")
  echo "Mounting (read-only):  ${HOST_CA_ANCHOR_DIR} -> ${CONTAINER_CA_ANCHOR_DIR} (host trust anchors)" >&2
  MOUNTS_CONTENT+="${HOST_CA_ANCHOR_DIR} -> ${CONTAINER_CA_ANCHOR_DIR} (read-only)\n"
}

# print_help writes launcher usage to stdout. tagline describes what makes the
# calling launcher distinct (image, networking); everything else is shared, so
# all three launchers document mounts identically.
print_help() {
  local toolname="$1"
  local tagline="$2"
  cat <<EOF
$toolname - $tagline

USAGE:
  $toolname [MOUNT ...]
  $toolname init
  $toolname -h | --help

  $toolname init   Copy the bundled localdev-mounts.toml.example into the current
                   directory as $MOUNT_FILE_NAME, then exit. Edit that file to
                   list the folders to mount. Refuses to overwrite an existing one.

Launches a containerized development environment with the current directory
mounted read-write as the workspace at /<current-dir-name>. Your global agent
configs (~/.claude, ~/.opencode, ~/.pi, ~/.kit, ~/.goprojdex), SSH keys, forwarded SSH agent,
and any extra TLS trust anchors installed on the host are mounted automatically.

MOUNT ARGUMENTS (extra host folders, all optional):
  <path>          Mount host folder read-only  at /external/<name> (default)
  -ro <path>      Mount host folder read-only  at /external/<name> (explicit)
  -rw <path>      Mount host folder read-write at /external/<name>
  /dev/<device>   Pass a device through to the container

  Example:
    $toolname /path/to/reference -rw /path/to/shared-output

ENVIRONMENT:
  LOCALDEV_MOUNTS   Semicolon-separated mounts applied alongside CLI args.
                    Prefix an entry with 'rw:' for read-write; 'ro:' or no
                    prefix is read-only.
                      export LOCALDEV_MOUNTS="/data/refs;rw:/data/out"
  ANTHROPIC_API_KEY If set, passed through for Claude Code authentication.
  HOST_CA_ANCHOR_DIR
                    Host directory holding extra TLS trust anchors (*.crt).
                    Defaults to /usr/local/share/ca-certificates. When it holds
                    any anchors they are mounted read-only and the container
                    rebuilds its CA bundle from them at startup, so HTTPS behaves
                    the same inside the container as on the host. Set this on
                    RHEL-family hosts:
                      export HOST_CA_ANCHOR_DIR=/etc/pki/ca-trust/source/anchors

PREDEFINED MOUNT FILE ($MOUNT_FILE_NAME):
  Drop a $MOUNT_FILE_NAME in the launch directory to mount a fixed set of
  folders every time, with no CLI flags. CLI args, LOCALDEV_MOUNTS, and this
  file all apply together as a union; any problem in the file aborts the launch.
  Requires python3 with tomllib (Python 3.11+) on the host.

  Example $MOUNT_FILE_NAME:

    [read-only]
    "/home/user/shared/docs" = "/external/docs"   # absolute host + container path
    "../sibling-repo"         = "&"                # relative host, mirror -> /sibling-repo

    [read-write]
    "/home/user/build-cache"  = "/external/cache"

  A destination may be an absolute container path, a path relative to the
  workspace, or "&" to mirror a relative source's layout. See
  $MOUNT_FILE_NAME.example in the localdev repo and README.md for details.
EOF
}

# handle_init_flag implements the `init` subcommand: `<launcher> init` copies the
# bundled localdev-mounts.toml.example into the launch directory as
# .localdev-mounts.toml, then exits. Sourced into the launcher, so exit terminates
# the launcher itself. Refuses to clobber an existing mount file so a hand-edited
# config is never silently lost. BASH_SOURCE[0] is this library, which is installed
# alongside the launchers and the example, so its directory locates the template.
handle_init_flag() {
  local toolname="$1"
  shift
  [[ "${1:-}" == "init" ]] || return 0

  local lib_dir example target
  lib_dir="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  example="${lib_dir}/localdev-mounts.toml.example"
  target="${MOUNT_FILE_NAME}"

  if [[ ! -f "$example" ]]; then
    echo "Error: bundled example not found: $example" >&2
    echo "       Reinstall the localdev launchers to restore it." >&2
    exit 1
  fi

  if [[ -e "$target" ]]; then
    echo "Error: $target already exists in $(pwd)." >&2
    echo "       Edit it directly, or remove it first to regenerate from the example." >&2
    exit 1
  fi

  cp "$example" "$target" || {
    echo "Error: failed to write $target in $(pwd)" >&2
    exit 1
  }

  echo "Created $target in $(pwd) from the bundled example."
  echo "Next: edit it to list the host folders to mount, then relaunch with '$toolname'."
  echo "  [read-only]  folders mounted read-only"
  echo "  [read-write] folders mounted read-write"
  exit 0
}

# handle_help_flag exits with usage if -h/--help appears anywhere in the args.
# Sourced into the launcher, so exit terminates the launcher itself.
handle_help_flag() {
  local toolname="$1"
  local tagline="$2"
  shift 2
  local arg
  for arg in "$@"; do
    if [[ "$arg" == "-h" || "$arg" == "--help" ]]; then
      print_help "$toolname" "$tagline"
      exit 0
    fi
  done
}

# collect_mounts is the single entry point the launchers call. It initializes
# the mount globals, reserves the managed container targets, then applies CLI,
# environment, and file mounts in that order.
collect_mounts() {
  local toolname="$1"
  local dirname="$2"
  shift 2

  VOLUME_MOUNTS=()
  DEVICE_MOUNTS=()
  MOUNT_ERRORS=0
  MOUNTS_CONTENT="# ${toolname} mount map\n# HOST PATH -> CONTAINER PATH (mode)\n"
  USED_TARGETS=()

  register_target "/${dirname}" "workspace"
  local reserved
  for reserved in "${RESERVED_TARGETS[@]}"; do
    USED_TARGETS["$reserved"]="reserved (managed mount)"
  done

  _process_cli_mounts "$@"
  _process_env_mounts
  _process_file_mounts "/${dirname}"
}

# configure_claude_state mounts the host's Claude Code state into the container.
#
# Claude Code keeps its state in two places, and BOTH must be mounted or login does not
# survive a container restart:
#
#   ~/.claude/          directory: credentials (.credentials.json), history, settings,
#                       plugin cache and registry
#   ~/.claude.json      FILE at HOME root: account linkage, onboarding and project state
#
# Mounting only the directory -- which is what this used to do -- leaves .claude.json
# absent on every start, so Claude Code sees no linked account and prompts for login even
# though .credentials.json is sitting in the mounted directory unused.
#
# LOCALDEV_CLAUDE_STATE selects which host directory supplies that pair (default $HOME):
#
#   shared (default)   The host's own state. Convenient -- host plugins and login are
#                      immediately available -- but host and container run different
#                      Claude Code builds against one mutable registry and can reset each
#                      other's state. A container session has been observed emptying the
#                      host's installed_plugins.json.
#
#   isolated           Point LOCALDEV_CLAUDE_STATE at a directory used only by containers
#                      (e.g. ~/.localdev-claude). The container gets its own credential and
#                      plugin state, and cannot damage the host's. Costs one extra login.
#
# Sets: CLAUDE_MOUNT.  Appends to: MOUNTS_CONTENT
configure_claude_state() {
  local state="${LOCALDEV_CLAUDE_STATE:-$HOME}"
  local dir="$state/.claude"
  local json="$state/.claude.json"
  CLAUDE_MOUNT=()

  mkdir -p "$dir" 2>/dev/null || true
  if [[ ! -d "$dir" || ! -r "$dir" ]]; then
    echo "Warning: $dir is missing or unreadable; Claude Code state not mounted" >&2
    ((MOUNT_ERRORS++))
    return 0
  fi

  # podman creates a DIRECTORY when bind-mounting a path that does not exist, which would
  # make Claude Code fail on a directory where it expects a JSON file. Seed it instead.
  if [[ ! -e "$json" ]]; then
    printf '{}\n' > "$json" 2>/dev/null || true
  fi

  CLAUDE_MOUNT=("-v" "$dir:/home/developer/.claude:rw")
  MOUNTS_CONTENT+="$dir -> /home/developer/.claude (read-write)\n"
  if [[ -f "$json" && -r "$json" ]]; then
    CLAUDE_MOUNT+=("-v" "$json:/home/developer/.claude.json:rw")
    MOUNTS_CONTENT+="$json -> /home/developer/.claude.json (read-write)\n"
  else
    echo "Warning: $json unusable; login will not persist across container restarts" >&2
  fi

  if [[ "$state" == "$HOME" ]]; then
    echo "Mounting (read-write): $dir + .claude.json (shared with host)" >&2
  else
    echo "Mounting (read-write): $dir + .claude.json (isolated from host)" >&2
  fi
}
