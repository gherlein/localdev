# Design: Predefined mount file for localdev launchers

Date: 2026-07-08
Status: Approved

## Problem

The launchers (`localdev`, `localdevnet`, `localfull`) mount extra host folders
into the container via CLI arguments (`-rw <path>`, `-ro <path>`, bare `<path>`)
and the `LOCALDEV_MOUNTS` environment variable. There is no way to record a
per-project set of folder mounts so that simply running `localdev` in a project
directory mounts them automatically.

This design adds a per-project file that predefines a set of host folders to
mount read-only or read-write when the container starts. Existing CLI and
environment-variable mounts continue to work unchanged.

## Discovery

- Filename: `.localdev-mounts.toml`.
- Discovered **only in the launch working directory** (the workspace being
  mounted). No home-directory or global lookup.
- If the file is absent, launcher behavior is exactly as today.
- If present, it is parsed and its mounts are merged with CLI and environment
  mounts.

## File format

TOML, with one section per mount mode. Each entry is a `src = dest` pair where
the key is the host source path and the value is the container destination.

```toml
[read-only]
"/home/greg/shared/docs" = "/external/docs"
"../sibling-repo"        = "&"

[read-write]
"/abs/build/cache"       = "/external/cache"
"../notes"               = "&"
```

- Section names: `[read-only]` and `[read-write]`. A missing section is fine
  (treated as empty). Any other top-level section name is a file error.
- Keys (host source paths) must be quoted TOML strings because they contain
  `/`, `.`, and `-`.
- TOML forbids duplicate keys within a section, so the same host directory
  cannot be mounted twice within one mode by accident.

### `src` (host path)

- Absolute, or relative to the launch working directory.
- Resolved through the launcher's existing `resolve_path` and readability
  checks (same path handling as the CLI arguments use).
- A `src` beginning with `/dev/` is a file error. The file is for folders only;
  device passthrough remains a CLI/environment feature.

### `dest` (container path)

`dest` may be one of:

1. An **absolute** container path (e.g. `/external/docs`).
2. A **relative** path, resolved against the workspace mount point
   (`/<dirname>`).
3. The literal `&`, which resolves the *relative* `src` against the workspace
   mount point, mirroring the host layout.

`&` semantics: with launch cwd `/home/greg/localdev` (workspace `/localdev`),
`"../sibling-repo" = "&"` mounts the host `../sibling-repo` at `/sibling-repo`,
the sibling of the workspace, so relative navigation (`../sibling-repo`) resolves
identically inside the container and on the host.

Constraints (each a file error):

- `&` requires a relative `src`. `&` with an absolute `src` is a file error.
- Any **workspace-relative resolution** (`&`, or a relative `dest`) that
  resolves to a path **inside** the workspace (e.g. `"./tools"` ->
  `/<dirname>/tools`) is a file error: it is already part of the mounted
  workspace. Use an explicit absolute `dest` if a distinct mount is intended.
  An absolute `dest` is the user's explicit choice and is not subject to this
  check (only its collisions are).
- Any workspace-relative resolution that resolves **above** the container root
  (e.g. `"../../x"` from a top-level workspace) is a file error.
- After resolution, every `dest` must be an absolute container path.

Intermediate destination directories are created automatically: podman
`mkdir -p`s the bind-mount target, so nested destinations such as
`/external/a/b/c` work without extra handling.

## Validation policy: hard-fail on any file error

If `.localdev-mounts.toml` is present, the launcher aborts before `podman run`
on any of the following. Predefined mounts are intentional configuration, so a
broken file stops the launch rather than silently starting a misconfigured
container.

- Malformed TOML, or an unexpected top-level section.
- No host `python3`, or `python3` without `tomllib` (Python 3.11+).
- A `src` that is missing, unreadable, or not a directory.
- A `src` beginning with `/dev/`.
- `&` used with an absolute `src`.
- A relative `src`/`&` that resolves inside the workspace or above `/`.
- A `dest` that is not absolute after resolution.
- The same `src` appearing in both `[read-only]` and `[read-write]`
  (mode conflict).
- Any **target collision** (see Precedence).

Error messages name the offending entry (and, for collisions, both colliding
entries) so the cause is obvious.

## Precedence and collisions

All three mount sources apply together as a union:

- CLI arguments (`-rw`, `-ro`, bare path)
- `LOCALDEV_MOUNTS` environment variable
- `.localdev-mounts.toml`

No source overrides another. If any two mounts resolve to the same container
target, the launch aborts with a message naming both. This includes collisions
against **reserved/managed targets** that the launcher already mounts:

- The workspace: `/<dirname>`
- Home-directory mounts under `/home/developer/**` (`.claude`, `.opencode`,
  `.pi`, `pi-agent`, `.kit`, `.kit.yml`, `bin`, `.npm`, `.ssh`, `mounts`)
- `/ssh-agent`
- `/external/dotfiles`

There is a single flat container-side target namespace; the launcher refuses to
let two mounts land on the same target.

File mounts are appended to the in-container mount map (`~/mounts`) alongside the
existing mounts, so the map reflects every active mount.

## Code structure

The mount logic (`resolve_path`, `add_ro_mount`, `add_rw_mount`, the CLI
argument loop, and the `LOCALDEV_MOUNTS` loop) is currently duplicated
byte-for-byte across the three launchers (differing only in the header comment
and target image name).

- Extract that shared logic, plus the new TOML-file parser, into a new
  `localdev-mounts.sh`.
- Each launcher sources it relative to its own resolved location:
  `source "$(dirname "$(readlink -f "$0")")/localdev-mounts.sh"`.
- If the library is missing (e.g. a stale or partial install), the launcher
  exits with a clear error telling the user to reinstall.
- `install.sh` gains `localdev-mounts.sh` in its `SCRIPTS` download list so it
  is installed into `~/bin` alongside the launchers.

TOML is parsed **host-side** in the launcher (before `podman run`) with
`python3 -c` using `tomllib`. If `python3`/`tomllib` is unavailable, the
launcher hard-fails with a clear message.

## Hygiene and documentation

- Recommend adding `.localdev-mounts.toml` to `.gitignore` because it typically
  contains host-specific absolute paths. Files that use only relative paths are
  shareable and may be committed at the user's discretion.
- README gains a section documenting the file: discovery, schema, the `&`
  shorthand, precedence, and the hard-fail policy.

## Out of scope

- Home-directory or global mount files.
- Device (`/dev/*`) passthrough via the file.
- Automatic target de-duplication or precedence-based overriding (collisions are
  always fatal).
