# Isolated Development Container

A feature-rich containerized development environment for safely using Claude Code CLI and other AI assistants in "dangerous mode" for multi-language development.

## How to Use

Once the launcher scripts are installed (see [Quick Start](#quick-start)), day-to-day use is:

```bash
cd ~/src/my-project
localdev
```

That launches the container with your current directory mounted read-write as the
workspace at `/<directory-name>`. Your global agent configs (`~/.claude` and
`~/.claude.json`, `~/.opencode`, `~/.pi`, `~/.omp`, `~/.kit`, `~/.goprojdex`), SSH keys, and forwarded SSH agent are mounted
automatically. Three launchers are available:

- **`localdev`** - lightweight container, isolated networking (default)
- **`localdevnet`** - same container with `--network host` (reach localhost/LAN services)
- **`localfull`** - full-featured container (Java, Atlassian CLI, multiple Node versions)

Run `localdev -h` for full usage.

### Claude Code state: shared or isolated

Claude Code keeps its state in **two** places, and both are mounted, because both are needed for a login to survive a container restart:

| Path | Holds |
|------|-------|
| `~/.claude/` | credentials, history, settings, plugin cache and registry |
| `~/.claude.json` | account linkage, onboarding state, per-project state |

The second is a *file* at the root of your home directory, not inside the first. Mounting only the directory leaves `.claude.json` absent on every start, so Claude Code sees no linked account and prompts for login each launch — even though the credential is sitting in the mounted directory unused.

By default both come from your own `$HOME`, so the container shares state with the host. That is convenient: your plugins and your login are immediately available inside.

It has a cost, though. Host and container run different Claude Code builds against one mutable registry, and they can reset each other's state — a container session emptying the host's `installed_plugins.json`, disabling its plugins, has been observed. If that matters to you, point `LOCALDEV_CLAUDE_STATE` at a directory used only by containers:

```bash
export LOCALDEV_CLAUDE_STATE="$HOME/.localdev-claude"
```

The launcher then mounts `$LOCALDEV_CLAUDE_STATE/.claude` and `$LOCALDEV_CLAUDE_STATE/.claude.json`, creating them on first use. The container gets its own credential and plugin state and cannot damage the host's. The cost is one extra login, and that plugins must be provisioned separately in that directory — for private plugin marketplaces the container may not be able to reach them at all, in which case copy the relevant `plugins/marketplaces/` and `plugins/cache/` subtrees across from your host.

The startup banner says which mode is in effect — `(shared with host)` or `(isolated from host)`.

### Mounting extra folders

Often you need folders from outside the workspace inside the container - reference
repos, a shared build cache, generated output. There are three ways to mount them,
and they all apply together as a union:

**1. On the command line** (one-off):

```bash
localdev /path/to/reference          # read-only (default)
localdev -ro /path/to/reference      # read-only (explicit)
localdev -rw /path/to/shared-output  # read-write
localdev /path/to/refs -rw /path/to/out   # mix freely
```

Each folder lands at `/external/<folder-name>` inside the container.

**2. Via the `LOCALDEV_MOUNTS` environment variable** (per-shell):

```bash
export LOCALDEV_MOUNTS="/path/to/refs;rw:/path/to/out"   # ';'-separated, 'rw:' for read-write
localdev
```

**3. Via a per-project config file, `.localdev-mounts.toml`** (recommended for a
stable set of mounts). Drop this file in the directory you launch from and every
launch there mounts those folders automatically - no flags, no env vars.

The fastest way to create one is the `init` subcommand, which copies the bundled
template into the current directory:

```bash
localdev init
# -> Created .localdev-mounts.toml in /path/to/my-project from the bundled example.
#    Next: edit it to list the host folders to mount, then relaunch with 'localdev'.
```

`init` never overwrites an existing `.localdev-mounts.toml` - it stops and tells you
to edit it directly. `localdevnet init` and `localfull init` behave identically.

Then edit the file. It has one section per mode; each entry is `source = destination`:

```toml
[read-only]
"/home/user/shared/docs" = "/external/docs"   # absolute source, absolute container path
"../sibling-repo"        = "&"                 # relative source, mirror layout -> /sibling-repo

[read-write]
"/home/user/build-cache" = "/external/cache"
"../notes"               = "&"
```

- **`source`** - the host folder: absolute, or relative to the launch directory.
  Device paths (`/dev/*`) are not allowed here; use the CLI for device passthrough.
- **`destination`** - an absolute container path, a path relative to the workspace,
  or **`&`** to mirror a *relative* source's layout (e.g. `"../sibling-repo" = "&"`
  mounts at `/sibling-repo`).

Unlike the CLI and env-var methods (which skip bad entries with a warning), **any
problem in `.localdev-mounts.toml` aborts the launch** - bad TOML, missing source,
colliding destination, etc. Parsing needs `python3` with `tomllib` (Python 3.11+)
on the host. A file using only relative paths and `&` is portable and safe to
commit; one with host-specific absolute paths should stay gitignored.

For the complete reference on mounts, see [Mounting External Directories](#mounting-external-directories) below.

## Quick Start

**Container Images:**
- `ghcr.io/gherlein/localdev:latest` - Lightweight (Node.js LTS, Go, essential tools)
- `ghcr.io/gherlein/localfull:latest` - Full-featured (Java 17, Atlassian CLI, multiple Node versions)

### Installation Methods

Choose one of these methods to get started:

#### Option 1: One-Liner Install (Easiest)

```bash
# Install launcher scripts
curl -fsSL https://raw.githubusercontent.com/gherlein/localdev/main/install.sh | bash

# Pull container image
podman pull ghcr.io/gherlein/localdev:latest

# Run
localdev
```

#### Option 2: Extract Scripts from Container

```bash
# Pull container image
podman pull ghcr.io/gherlein/localdev:latest

# Extract launcher scripts from the image
podman run --rm -v ~/bin:/output ghcr.io/gherlein/localdev:latest \
  sh -c 'cp /opt/localdev/bin/* /output/ && chmod +x /output/*'

# Run
localdev
```

#### Option 3: Clone Repository (For Contributors)

```bash
# Clone the repo
git clone https://github.com/gherlein/localdev.git
cd localdev

# Pull or build
make pull          # Pull pre-built image
# OR
make build         # Build locally

# Install scripts
make install

# Run
localdev
```

## Purpose

This Podman/Docker container provides an isolated environment where Claude Code and other AI assistants can operate with elevated permissions (`--dangerously-skip-permissions`) without compromising your host system. The container includes a comprehensive development toolchain for modern software development.

## Container Variants

Two container variants are available:

| Container | Script | Image | Description |
|-----------|--------|-------|-------------|
| **localdev** (default) | `localdev` | `ghcr.io/gherlein/localdev:latest` | Lightweight, fast-starting container with Node.js LTS, Go, and essential tools. Uses isolated container networking. |
| **localdevnet** | `localdevnet` | `ghcr.io/gherlein/localdev:latest` | Same as `localdev` but runs with `--network host`, sharing the host's network stack directly. Use when the container needs to reach localhost services or LAN addresses. |
| **localfull** | `localfull` | `ghcr.io/gherlein/localfull:latest` | Full-featured container with Java 17, Atlassian CLI, multiple Node.js versions. Uses isolated container networking. |

### What's in localdev (default)
- Debian Bookworm slim base (fast startup)
- Node.js LTS only (via nvm)
- Go toolchain with essential tools
- Claude Code CLI, TypeScript, pnpm, eslint, prettier
- No Java, no Atlassian CLI

### What's in localfull
- Eclipse Temurin 17 JDK base
- Multiple Node.js versions (14, 18, LTS)
- Full Go toolchain with all tools
- Atlassian CLI (acli)
- Marp CLI, mermaid-cli, Hugo, and more

## Features

### Core Environment
- **Security**: Non-root user (developer) for best practices
- **Architecture Support**: AMD64 and ARM64
- **USB Passthrough**: Access to `/dev/bus/usb` for hardware development (Linux only, automatically disabled on macOS)

### Language Support

#### Go (v1.25.0)
- Full Go toolchain with proper GOPATH configuration
- Development tools: gopls (language server), goimports, godoc, gofumpt, govulncheck
- Linters: golangci-lint (v2.12.2, pinned release tarball w/ SHA-256 verification), staticcheck
- Debugging: Delve (dlv)
- Code generation: wire, gomodifytags, impl, gotests
- Mock generation: mockgen
- Formatting: golines (optional, may fail on some architectures)

#### Node.js (via NVM)
- **localdev**: Node.js LTS only
- **localfull**: Node.js 14.16.0, 18.18.2, and LTS
- Package managers: npm, pnpm
- TypeScript with ts-node
- Code quality: eslint, prettier
- **localfull only**: webpack, esbuild, jest, vitest, nodemon, npm-check-updates

#### Python
- Python 3 with pip
- uv package manager
- md2pdf tool

#### Java (localfull only)
- Eclipse Temurin JDK 17 (base image, provides JVM for Atlassian CLI and other tools)

### AI Assistants
- **Claude Code CLI** (`@anthropic-ai/claude-code`)
  - Global `~/.claude` configuration is natively available inside the container
  - Convenient alias: `clauded` (runs with `--dangerously-skip-permissions`)
  - Alternative alias: `copilotd` (runs with `--allow-all-tools`)
- **GitHub Copilot CLI** (`@github/copilot`)
- **oh-my-pi** (`omp`) - terminal coding agent, prebuilt binary in `~/.local/bin`
  - Global `~/.omp` configuration (config, skills, credential db) is mounted from the host
  - When `~/.omp/agent/config.yml` is a stow symlink into `~/dotfiles`, it resolves: the
    launchers mount `~/dotfiles` at both `/external/dotfiles` (for stow) and the host's own
    `~/dotfiles` path (so relative stow symlinks in mounted config dirs are not left dangling)

### Development Tools
- **Version Control**: Git, GitHub CLI (gh)
- **Atlassian**: Atlassian CLI (acli) - **localfull only**
- **Containerization**: Podman with rootless configuration
- **Documentation**: Marp CLI, mermaid-cli, md-to-pdf, pdf2md, Hugo - **localfull only**
- **Utilities**: jq, tree, curl, build-essential, file, xxd, zip, unzip
- **Multimedia**: ffmpeg, imagemagick, qpdf
- **Network**: libpcap-dev
- **USB**: usbutils, libusb-1.0, udev
- **Package Management**: Homebrew - **localfull only**

## Prerequisites

This project uses Podman instead of Docker for license compatibility and rootless container support.

### Install Podman

```bash
# Ubuntu/Debian
sudo apt-get install podman

# Or use the Makefile
make pre
```

See [podman.io](https://podman.io/docs/installation) for other platforms.

### Configuring Podman Machine Memory (macOS)

On macOS, Podman runs inside a virtual machine. The default memory allocation (2GB) is insufficient for building this container, which includes memory-intensive Go tool compilations (particularly `buf` and `protoc-gen-go`).

**Recommended: 16GB** for optimal build performance. Adjust based on your host system's available RAM.

```bash
# Stop the Podman machine
podman machine stop

# Set memory to 16GB (16384 MB)
podman machine set --memory 16384

# Start the machine
podman machine start

# Verify the configuration
podman machine list
```

**Guidelines for memory allocation:**
- **16GB or less host RAM**: Allocate 8GB (`--memory 8192`)
- **32GB or more host RAM**: Allocate 16GB (`--memory 16384`) (recommended)
- **64GB or more host RAM**: Allocate 24GB+ (`--memory 24576`) for maximum performance

If you encounter "signal: killed" errors during Go tool installations, your Podman machine memory is too low.

## Building the Container Locally

### Quick Build (Default Container)
```bash
make build
```

This builds the lightweight `ghcr.io/gherlein/localdev:latest` container with:
- Memory limit: 16GB
- Automatic architecture detection (amd64/arm64)
- Pull latest base images

### Build Full Container
```bash
make build-full
```

This builds the `ghcr.io/gherlein/localfull:latest` container with Java, Atlassian CLI, and additional tools.

### Build Both Containers
```bash
make all
```

### Build from Scratch (No Cache)
```bash
make no-cache           # Both containers
make no-cache-default   # Default container only
make no-cache-full      # Full container only
```

### Backwards Compatibility Aliases
```bash
make default  # Same as 'make build'
make full     # Same as 'make build-full'
```

### Manual Build
```bash
# Detect architecture
ARCH=$(uname -m)
if [ "$ARCH" = "x86_64" ]; then TARGETARCH=amd64; else TARGETARCH=arm64; fi

# Build default (lightweight) container
podman build -t ghcr.io/gherlein/localdev:latest --memory=16g --build-arg TARGETARCH=$TARGETARCH --pull .

# Build full container
podman build -t ghcr.io/gherlein/localfull:latest --memory=16g --build-arg TARGETARCH=$TARGETARCH --pull -f Containerfile.full .
```

## Publishing to Container Registry

After building locally, you can publish the containers to GitHub Container Registry (ghcr.io).

### Prerequisites for Publishing

**Note:** These instructions are for project contributors who need to publish container images. If you're just using the containers, skip to [Pulling and Running on Another Host](#pulling-and-running-on-another-host).

#### Authentication Requirements

You need:
1. Push permissions to the `gherlein/localdev` repository
2. Authentication to GitHub Container Registry with package write permissions

#### Authentication Method 1: Using GitHub CLI (Recommended)

If you already use `gh` CLI, this is the easiest method:

```bash
# Check if you're already authenticated
gh auth status

# Add package scopes to your existing token
gh auth refresh -s write:packages,read:packages

# This will open a browser - follow the prompts to authorize the additional scopes
```

After authorizing, login to ghcr.io:

```bash
# Login using your gh token
gh auth token | podman login ghcr.io -u gherlein --password-stdin
```

Verify the login:

```bash
podman login ghcr.io
# Should show: "Logged in to ghcr.io"
```

#### Authentication Method 2: Personal Access Token

If you don't use `gh` CLI or prefer a separate token:

1. Create a Personal Access Token (classic) at: https://github.com/settings/tokens/new
2. Give it a descriptive name (e.g., "localdev container publishing")
3. Select these scopes:
   - ✅ `write:packages` - Upload packages to GitHub Package Registry
   - ✅ `read:packages` - Download packages from GitHub Package Registry
4. Click "Generate token" and copy it immediately

Then login:

```bash
podman login ghcr.io -u gherlein
# When prompted for password, paste your Personal Access Token
```

#### Verifying Authentication

```bash
# Check stored credentials
cat ~/.config/containers/auth.json | grep ghcr.io

# Or verify you can pull (public images work without auth, but this confirms the credentials are valid)
podman pull ghcr.io/gherlein/localdev:latest
```

### Publishing Commands

Once authenticated, you can publish containers:

```bash
# Publish latest (default)
make publish          # Publishes ghcr.io/gherlein/localdev:latest
make publish-full     # Publishes ghcr.io/gherlein/localfull:latest
make publish-all      # Publish both containers

# Publish with semantic version (recommended for releases)
make publish VERSION=v1.0.0          # Publishes both v1.0.0 and latest
make publish-full VERSION=v1.2.0     # Publishes both v1.2.0 and latest
```

**Semantic Versioning:**
- When `VERSION` is specified (e.g., `v1.0.0`), the Makefile creates **two tags**: the version tag and `latest`
- Both tags are pushed to the registry
- Users can pin to specific versions (`ghcr.io/gherlein/localdev:v1.0.0`) or use latest
- Follow [semantic versioning](https://semver.org/): `vMAJOR.MINOR.PATCH`

Each publish command:
1. Builds the container if not already built (or if source changed)
2. Tags with specified VERSION (or `latest` if not specified)
3. If VERSION is not `latest`, also tags and pushes as `latest`
4. Pushes all tags to `ghcr.io/gherlein/localdev` or `ghcr.io/gherlein/localfull`
5. Makes the image available for others to pull

**Note:** Authentication credentials persist in `~/.config/containers/auth.json`, so you only need to login once per machine.

### Publishing Troubleshooting

**403 Forbidden error:**
```
Error: trying to reuse blob sha256:... received unexpected HTTP status: 403 Forbidden
```

This means authentication failed. Solutions:
- Check you're logged in: `podman login ghcr.io`
- Verify your token has `write:packages` scope
- Try logging out and back in: `podman logout ghcr.io && gh auth token | podman login ghcr.io -u gherlein --password-stdin`

**401 Unauthorized error:**

Your token may have expired. Re-run the authentication steps above.

**Image already exists:**

If you need to republish the same version, the push should still work (it will reuse existing layers). If you get conflicts, you may need to delete the package version from GitHub and republish.

### Release Workflow for Contributors

When creating a new release:

1. **Update version-specific documentation** (if any)
2. **Build and test locally:**
   ```bash
   make build VERSION=v1.0.0
   make run VERSION=v1.0.0
   # Test the container thoroughly
   ```

3. **Publish to registry:**
   ```bash
   make publish VERSION=v1.0.0
   ```

4. **Create GitHub Release:**
   - Go to https://github.com/gherlein/localdev/releases/new
   - Tag: `v1.0.0`
   - Title: `Release v1.0.0`
   - Description should include:
     ```markdown
     ## Container Images

     ```bash
     # Pull specific version
     podman pull ghcr.io/gherlein/localdev:v1.0.0
     podman pull ghcr.io/gherlein/localfull:v1.0.0

     # Or pull latest
     podman pull ghcr.io/gherlein/localdev:latest
     podman pull ghcr.io/gherlein/localfull:latest
     ```

     ## Changes
     - List of changes...
     ```

5. **Verify on registry:**
   - Check https://github.com/gherlein/localdev/pkgs/container/localdev
   - Verify both `v1.0.0` and `latest` tags are visible

### Inspecting Image Metadata

The containers include OCI annotations with standard metadata:

```bash
# View all labels/annotations
podman inspect ghcr.io/gherlein/localdev:latest | jq '.[0].Labels'

# View specific annotations
podman inspect ghcr.io/gherlein/localdev:latest | jq '.[0].Labels."org.opencontainers.image.source"'
podman inspect ghcr.io/gherlein/localdev:latest | jq '.[0].Labels."org.opencontainers.image.description"'
```

## Pulling and Running on Another Host

You can pull and use the pre-built containers on any host without building locally.

### Pull the Containers

```bash
# Pull latest version (default)
make pull
make pull-full

# Pull specific version
make pull VERSION=v1.0.0
make pull-full VERSION=v1.0.0

# Or manually with podman
podman pull ghcr.io/gherlein/localdev:latest
podman pull ghcr.io/gherlein/localfull:latest

# Pull specific version manually
podman pull ghcr.io/gherlein/localdev:v1.0.0
podman pull ghcr.io/gherlein/localfull:v1.0.0
```

### Install Launcher Scripts on New Host

**Method 1: One-Liner (Recommended)**

```bash
# Download and install launcher scripts
curl -fsSL https://raw.githubusercontent.com/gherlein/localdev/main/install.sh | bash

# Pull container images
podman pull ghcr.io/gherlein/localdev:latest
podman pull ghcr.io/gherlein/localfull:latest  # optional
```

**Method 2: Extract from Container**

```bash
# Pull the image first
podman pull ghcr.io/gherlein/localdev:latest

# Extract scripts from container
podman run --rm -v ~/bin:/output ghcr.io/gherlein/localdev:latest \
  sh -c 'cp /opt/localdev/bin/* /output/ && chmod +x /output/*'

# Or use the Makefile (requires cloning repo)
git clone https://github.com/gherlein/localdev.git
cd localdev
make pull
make install-scripts
```

**Method 3: Clone Repository**

```bash
git clone https://github.com/gherlein/localdev.git
cd localdev
make pull          # Or: make build to build locally
make install
```

All methods install the launcher scripts (`localdev`, `localdevnet`, `localfull`) to `~/bin/`.

**Verify Installation:**

```bash
# Check scripts are installed
which localdev

# Run
localdev
```

### Quick Start on New Host (No Clone)

If you just want to run the container without the launcher scripts:

```bash
# Pull the image
podman pull ghcr.io/gherlein/localdev:latest

# Run directly
podman run --rm -it \
  --userns=keep-id \
  -v "$(pwd):/workspace" \
  -w /workspace \
  ghcr.io/gherlein/localdev:latest \
  bash
```

## Running on a DigitalOcean Droplet

A DigitalOcean Droplet is just another Linux host, so the same launcher scripts and pre-built images work there. This gives you a remote, SSH-accessible dev box where Claude Code can run in dangerous mode without touching your laptop. Because you pull the pre-built image (rather than building it), a modest Droplet is sufficient.

### 1. Create the Droplet

Recommended baseline:

| Setting | Value |
|---------|-------|
| Image | Ubuntu 24.04 LTS |
| Plan | Basic, 2 vCPU / 4 GB RAM (pulling the image, not building) |
| Auth | SSH key (not password) |
| Region | Closest to you for lowest SSH latency |

Building the container locally on the Droplet (`make build`) needs ~16 GB RAM; pulling the published image does not, so size up only if you intend to build.

Via the control panel, or with the `doctl` CLI:

```bash
# Authenticate doctl once (creates a token at cloud.digitalocean.com/account/api)
doctl auth init

# Create the Droplet (replace the SSH key fingerprint with yours from `doctl compute ssh-key list`)
doctl compute droplet create localdev \
  --image ubuntu-24-04-x64 \
  --size s-2vcpu-4gb \
  --region nyc3 \
  --ssh-keys <your-ssh-key-fingerprint>

# Get its public IP
doctl compute droplet list localdev
```

### 2. Connect and Install Podman

SSH in, then create a non-root user (rootless Podman and `--userns=keep-id` expect a normal user with subuid/subgid mappings):

```bash
ssh root@<droplet-ip>

# Create a working user with sudo and a login shell
adduser dev
usermod -aG sudo dev

# Install Podman
apt-get update && apt-get install -y podman

# Ubuntu 24.04 configures /etc/subuid and /etc/subgid for new users automatically.
# Verify the new user has mappings (required for --userns=keep-id):
grep dev /etc/subuid /etc/subgid

# Switch to the working user for everything below
su - dev
```

### 3. Install Launcher Scripts and Pull the Image

```bash
# Install launcher scripts to ~/bin
curl -fsSL https://raw.githubusercontent.com/gherlein/localdev/main/install.sh | bash

# Ensure ~/bin is on PATH (add to ~/.bashrc if the installer warned you)
export PATH="$HOME/bin:$PATH"

# Pull the image
podman pull ghcr.io/gherlein/localdev:latest
```

### 4. Authenticate Claude Code

The launcher passes `ANTHROPIC_API_KEY` through to the container if it is set on the host. Either export it before running, or run `claude` once inside the container and complete the interactive login:

```bash
# Option A: API key (the launcher forwards this env var into the container)
export ANTHROPIC_API_KEY="sk-ant-..."

# Option B: log in interactively the first time you start `claude` inside the container
```

Set the key in `~/.bashrc` (not in a repo file) so it survives reconnects. The mounted `~/.claude` directory persists your Claude config and login between container runs.

### 5. Run

```bash
# Clone or create your project on the Droplet, then launch from inside it
git clone git@github.com:you/your-project.git
cd your-project
localdev
```

### Droplet Notes

- **Networking**: `localdev` uses isolated container networking. Use `localdevnet` (host networking) if the container must reach services on the Droplet's localhost or private VPC.
- **USB passthrough**: automatically disabled — cloud Droplets have no `/dev/bus/usb`. All other functionality is unaffected.
- **Persistence**: the container runs with `--rm`, but your project directory and `~/.claude` live on the Droplet's disk and persist across runs and reboots.
- **Cost**: destroy the Droplet when idle (`doctl compute droplet delete localdev`) to stop billing; the image can be re-pulled in minutes. Consider a snapshot if you want to preserve installed state.
- **Firewall**: restrict inbound to SSH (port 22). Nothing in `localdev` needs to expose ports unless your own project does.

## Using the Container

### Launcher Scripts

Three scripts provide convenient access to the containers with automatic directory mounting and support for read-only external directories.

- **`localdev`** - launches the lightweight container with isolated networking (default)
- **`localdevnet`** - launches the same lightweight container with `--network host`, sharing the host's network stack; use this when the container needs to connect to services running on localhost or your LAN
- **`localfull`** - launches the full-featured container (Java, Atlassian CLI, multiple Node versions) with isolated networking

#### Installation
```bash
# Copy all launchers to your bin directory
make install

# Or manually
cp localdev localdevnet localfull ~/bin/
chmod +x ~/bin/localdev ~/bin/localdevnet ~/bin/localfull
```

#### Basic Usage

```bash
# Run in current directory (isolated networking)
./localdev

# Run with host networking (reach localhost/LAN services)
./localdevnet

# Run full container (Java, Atlassian CLI, multiple Node versions)
./localfull

# Or if installed to ~/bin
localdev
localdevnet
localfull
```

This mounts your current working directory into the container at `/<directory-name>`.

#### First Run Performance

The first run of a new container will be noticeably slow (30-60+ seconds) due to:
- **User namespace setup**: Podman's `--userns=keep-id` creates UID/GID mappings on first use
- **Overlay filesystem initialization**: The container's layered filesystem requires initial setup
- **Device permission checks**: USB passthrough (`--device /dev/bus/usb`) adds overhead

Subsequent runs are much faster as these mappings and caches persist between sessions.

### Mount Architecture

The `localdev` script creates the following mount structure:

```
Container Filesystem
├── /<project-name>/        # Your current directory (read-write)
├── /home/developer/.claude/ # Host ~/.claude directory (read-write, native path)
│   ├── CLAUDE.md          # Global Claude instructions
│   ├── settings.json      # Claude settings
│   └── ...                # Other Claude configuration
└── /external/             # Additional read-only mounts
    ├── repo1/
    ├── repo2/
    └── ...
```

### Global `.claude` Directory

The script automatically mounts your host's `~/.claude` directory to the native home directory location inside the container:

- **Location**: `$HOME/.claude` → `/home/developer/.claude` (i.e. `~/.claude` inside the container)
- **Permissions**: Read-write
- **Auto-create**: The directory is created on the host if it doesn't exist
- **Native discovery**: Claude Code natively reads from `~/.claude`, so no special flags are needed

This enables:
- Global `CLAUDE.md` instructions available in all projects
- Persistent Claude settings across sessions
- Shared slash commands and configurations

### Mounting External Directories

The launchers mount additional directories under `/external/<directory-name>` inside the container. Directories are mounted read-only by default. Use `-rw` to mount a directory read-write.

Each launcher prints a summary of every mount before starting the container, and writes a `~/mounts` file inside the container with the full host→container path mapping.

#### Mount Flags

| Syntax | Effect |
|--------|--------|
| `./localdev /path/to/dir` | Mount read-only (default) |
| `./localdev -ro /path/to/dir` | Mount read-only (explicit) |
| `./localdev -rw /path/to/dir` | Mount read-write |
| `./localdev init` | Create a starter `.localdev-mounts.toml` in the current directory, then exit |

Flags apply to the single path that immediately follows them. Multiple paths and flags may be mixed freely.

#### Method 1: Command Line Arguments

```bash
# Read-only (default) — same as before
./localdev /path/to/reference

# Explicit read-only
./localdev -ro /path/to/reference

# Read-write
./localdev -rw /path/to/shared-output

# Mixed: one read-only, one read-write
./localdev /path/to/reference -rw /path/to/shared-output

# Multiple paths
./localdev /path/to/repo1 /path/to/repo2 -rw /path/to/shared
```

Example output:
```
Mounting (read-only):  /home/user/reference-code -> /external/reference-code
Mounting (read-write): /home/user/shared-output -> /external/shared-output
Mounting (read-write): /home/user/.claude -> /home/developer/.claude
Mounting (read-write): /home/user/myproject -> /myproject (workspace)
```

#### Method 2: Environment Variable

Set `LOCALDEV_MOUNTS` with semicolon-separated entries. Prefix with `rw:` for read-write, or `ro:` / no prefix for read-only.

```bash
# Read-only entries (no prefix or ro: prefix)
export LOCALDEV_MOUNTS="/home/user/reference-code;ro:/home/user/docs"

# Read-write entry
export LOCALDEV_MOUNTS="rw:/home/user/shared-output"

# Mixed
export LOCALDEV_MOUNTS="/home/user/reference;rw:/home/user/shared-output"

./localdev
```

#### Method 3: Predefined Mount File (`.localdev-mounts.toml`)

Drop a `.localdev-mounts.toml` file in the directory you launch from. If present, its
folders are mounted automatically every time you start a launcher there — no CLI flags or
environment variables needed. This is the way to record a stable, per-project set of mounts.

The quickest way to create one is `localdev init` (or `localdevnet init` / `localfull init`),
which copies the bundled `localdev-mounts.toml.example` template into the current directory as
`.localdev-mounts.toml`. It refuses to overwrite an existing file, so a hand-edited config is
never clobbered. You can also copy `localdev-mounts.toml.example` by hand.

The file has one section per mode; each entry is `source = destination`, where `source` is
the host folder and `destination` is the container path:

```toml
[read-only]
"/home/user/shared/docs" = "/external/docs"   # absolute source, absolute container path
"../sibling-repo"        = "&"                 # relative source, mirror layout -> /sibling-repo

[read-write]
"/home/user/build-cache" = "/external/cache"
"../notes"               = "&"
```

- **`source`** is absolute, or relative to the launch directory. Device paths (`/dev/*`) are
  not allowed here — use the CLI or environment variable for device passthrough.
- **`destination`** is an absolute container path; or a path relative to the workspace mount
  (`/<directory-name>`); or the shorthand **`&`**, which mirrors a *relative* source's layout
  under the container so the same relative path resolves inside and out (e.g. with workspace
  `/myproject`, `"../sibling-repo" = "&"` mounts at `/sibling-repo`).
- Intermediate destination folders are created automatically.

Unlike CLI and environment mounts (which skip bad entries with a warning), **any problem in
the mount file is fatal** — the launcher aborts before starting the container. That includes
malformed TOML, a missing/unreadable source, `&` with an absolute source, a destination that
lands inside the workspace or above the container root, the same source in both sections, and
any destination that collides with another mount or a managed path (the workspace,
`/home/developer/*`, `/ssh-agent`, `/external/dotfiles`).

Because the file usually contains host-specific absolute paths, add it to your project's
`.gitignore`. A file that uses only relative paths and `&` is portable and safe to commit.

Requires `python3` with `tomllib` (Python 3.11+) on the host to parse the file.

#### Combining Methods

All three sources apply together as a union — CLI arguments, `LOCALDEV_MOUNTS`, and
`.localdev-mounts.toml`. No source overrides another; if any two mounts resolve to the same
container path, the launcher aborts and names both.

```bash
export LOCALDEV_MOUNTS="/home/user/common-libs"
./localdev -rw /home/user/project-specific-output
# plus whatever .localdev-mounts.toml defines in this directory
```

#### The `~/mounts` File

After launching, a file at `~/mounts` inside the container lists every external mount:

```
# localdev mount map
# HOST PATH -> CONTAINER PATH (mode)
/home/user/reference-code -> /external/reference-code (read-only)
/home/user/shared-output -> /external/shared-output (read-write)
/home/user/.claude -> /home/developer/.claude (read-write)
```

#### Requirements for External Mounts
- Paths must be absolute (not relative)
- Directories must exist and be readable
- Invalid paths are skipped with warnings

### Manual Container Usage

#### Simple Run
```bash
# Using Makefile (default container)
make run

# Full container
make run-full

# Or manually
podman run --rm -it -v "$(pwd):/workspace" ghcr.io/gherlein/localdev:latest bash      # default
podman run --rm -it -v "$(pwd):/workspace" ghcr.io/gherlein/localfull:latest bash     # full
```

#### Custom Mount Points
```bash
# Mount specific project directory
podman run --rm -it -v "/path/to/project:/workspace" ghcr.io/gherlein/localdev:latest bash

# Multiple mounts
podman run --rm -it \
  -v "$(pwd):/workspace" \
  -v "/path/to/libs:/libs:ro" \
  -v "$HOME/.claude:/home/developer/.claude:rw" \
  ghcr.io/gherlein/localdev:latest bash
```

## Inside the Container

### Using Claude Code

```bash
# Standard invocation (finds ~/.claude config natively)
claude

# With convenient alias (dangerous mode)
clauded

# Or full command
claude --dangerously-skip-permissions

# Alternative for copilot compatibility
copilotd
```

**Note**: Claude Code natively reads from `~/.claude`, which is mounted from your host's `~/.claude` directory. No special flags are needed.

### Accessing External Mounts

If you mounted external directories using the `localdev` script:

```bash
# List external directories
ls -la /external/

# Access specific external directory
cd /external/reference-code
cat /external/docs/api-spec.md
```

### Node.js Version Management (localfull only)

Multiple Node.js versions are only available in the `localfull` container:

```bash
# Switch Node.js versions
nvm use 14
nvm use 18
nvm use default  # LTS

# List installed versions
nvm list
```

Note: The default `localdev` container only includes Node.js LTS.

### USB Device Access

The container includes USB passthrough for hardware development on Linux systems. USB passthrough is automatically disabled on macOS as `/dev/bus/usb` is not available on that platform.

```bash
# List USB devices (Linux only)
lsusb

# Access USB devices for development
# (requires appropriate permissions on host)
```

**Note**: On macOS, USB device access from within the container is not supported due to platform limitations.

### Development Workflow Example

```bash
# Start container with external reference code
./localdev /home/user/api-reference

# Inside container
cd /myproject

# Your global CLAUDE.md is available
cat ~/.claude/CLAUDE.md

# Access external reference
cat /external/api-reference/examples/auth.go

# Use Claude to help with development
clauded

# Build and test
go build ./...
go test ./...
npm test
```

## Security Considerations

### Container Isolation
- **Filesystem**: Only mounted directories are accessible
- **Network**: Isolated container network (`localdev`, `localfull`) or host network (`localdevnet`)
- **User**: Runs as non-root `developer` user (UID/GID 1000)
- **User Namespace**: `--userns=keep-id` ensures files created in container have correct host ownership
- **Cleanup**: Use `--rm` flag for automatic container removal

### Read-Only Mounts
External directories mounted by the `localdev` script are read-only, preventing accidental modifications to reference code or shared libraries.

### Host Protection
The container isolates AI assistants' file operations from your host system. Even in "dangerous mode," Claude can only affect files within mounted directories.

### Best Practices
1. Only mount directories you need
2. Use read-only mounts (`:ro`) for reference materials
3. Review changes before committing from host
4. Don't mount sensitive directories like `~/.ssh` unless necessary
5. Use version control for all work

## Architecture

### Directory Structure Inside Container

```
/
├── <project-name>/        # Dynamic working directory (your pwd)
├── home/developer/.claude/ # Global Claude configuration (from host ~/.claude)
│   ├── CLAUDE.md         # Global instructions
│   ├── settings.json     # Claude settings
│   └── commands/         # Custom slash commands
├── external/              # External read-only mounts (via localdev script)
│   ├── repo1/
│   ├── repo2/
│   └── ...
├── usr/local/go/          # Go installation
├── usr/local/nvm/         # Node.js version manager
├── home/developer/        # Developer user home
│   ├── go/               # GOPATH
│   │   ├── bin/
│   │   ├── pkg/
│   │   └── src/
│   └── .local/bin/       # uv and tools
└── home/linuxbrew/        # Homebrew installation
```

### Environment Variables

The container sets up these key environment variables:

```bash
GOROOT=/usr/local/go
GOPATH=/home/developer/go
NVM_DIR=/usr/local/nvm
PATH includes:
  - /usr/local/go/bin
  - /home/developer/go/bin
  - /usr/local/nvm/versions/node/<version>/bin
  - /home/developer/.local/bin
  - /home/linuxbrew/.linuxbrew/bin
```

### Podman Options Used

The `localdev` script runs the container with these options:

| Option | Purpose |
|--------|---------|
| `--userns=keep-id` | Maps container user to host user for correct file ownership |
| `--device /dev/bus/usb` | Enables USB device passthrough (Linux only, automatically skipped on macOS) |
| `--group-add keep-groups` | Preserves host group memberships |
| `-e HOST_UID/HOST_GID` | Passes host user IDs for reference |
| `--network host` | (`localdevnet` only) Shares host network stack instead of isolated container network |
| `-v <path>:/external/<name>:ro` | External directory mounted read-only (default, or explicit `-ro` flag) |
| `-v <path>:/external/<name>:rw` | External directory mounted read-write (`-rw` flag) |
| `-v <tmpfile>:~/mounts:ro` | Host→container path map file, readable at `~/mounts` inside the container |
| `-v <anchors>:/usr/local/share/ca-certificates:ro` | Extra host TLS trust anchors, mounted only when the host has some |
| `-e REFRESH_CA_CERTS=1` | Tells the entrypoint to rebuild the container CA bundle from those anchors |
| `-e NODE_EXTRA_CA_CERTS=...` | Points Node/Bun runtimes at the rebuilt bundle |

### Host TLS Trust Anchors

The images ship only their distribution's stock CA bundle. On a host with extra
trust anchors installed — a corporate TLS-inspection root, a VPN appliance CA, an
internal CA — HTTPS calls that succeed on the host fail certificate verification
inside the container, because the container has never seen that root.

The launchers close that gap automatically. If `/usr/local/share/ca-certificates`
holds any `*.crt` files, it is mounted read-only, the entrypoint runs
`update-ca-certificates` to rebuild `/etc/ssl/certs/ca-certificates.crt`, and
`NODE_EXTRA_CA_CERTS` is set to that rebuilt bundle.

Both steps are needed. Rebuilding the system bundle is what `curl`, `git`, and the
Go toolchain read. `NODE_EXTRA_CA_CERTS` is separate because the Node and Bun
runtimes behind Claude Code and opencode verify against roots compiled into the
binary and never consult the system store.

When the host has no extra anchors — the common case — nothing is mounted, no
environment variable is set, and the container bundle is untouched.

On RHEL-family hosts, anchors live elsewhere; point the launcher at them:

```bash
export HOST_CA_ANCHOR_DIR=/etc/pki/ca-trust/source/anchors
```

## Troubleshooting

### Build Issues

**Out of Memory (OOM) errors during build:**
- **macOS users**: The Podman machine needs sufficient memory. See [Configuring Podman Machine Memory](#configuring-podman-machine-memory-macos) for setup instructions.
- The Makefile sets `--memory=16g` for the build process
- The default `localdev` container requires less memory than `localfull`
- If you see "signal: killed" during Go tool installations when building `localfull`, increase Podman machine memory to 16GB
- Symptoms include compilation failures for `buf`, `protoc-gen-go`, or other Go tools

**Architecture detection fails:**
- Manually set `TARGETARCH=amd64` or `TARGETARCH=arm64`

### Runtime Issues

**External mount not appearing:**
- Verify the path is absolute
- Check the directory exists on host
- Look for warning messages from the script

**Permission denied errors:**
- Ensure mounted directories have appropriate read permissions
- The container runs as UID/GID 1000
- The `--userns=keep-id` option should map permissions correctly

**Command not found inside container:**
- For npm packages: ensure nvm is loaded (`. $NVM_DIR/nvm.sh`)
- For Go tools: check `$GOPATH/bin` is in PATH
- The container's `.bashrc` should load these automatically

**Claude global config not loading:**
- Verify `~/.claude` exists on your host (the launcher auto-creates it)
- Check the mount message when starting the container
- Run `ls ~/.claude` inside the container to verify the mount

**TLS/SSL certificate errors inside the container only:**

Symptoms are HTTPS failures that do not happen on the host — Claude Code reporting
`Unable to connect to Anthropic services` with `DEPTH_ZERO_SELF_SIGNED_CERT` or
`SELF_SIGNED_CERT_IN_CHAIN`, or `git`/`curl` rejecting a certificate the host accepts.

Compare the certificate issuer on both sides:

```bash
echo | openssl s_client -connect api.anthropic.com:443 -servername api.anthropic.com 2>&1 \
  | grep -E "^ *0 s:|^ *i:|Verify return"
```

- If the issuer differs from the real one (`Google Trust Services`) then something on
  the network is terminating TLS, and the container needs that interception root. Confirm
  the host has it in `/usr/local/share/ca-certificates/`, then relaunch — see
  [Host TLS Trust Anchors](#host-tls-trust-anchors). If the host trusts it via some other
  path, drop a copy of the root in that directory so it gets passed through.
- If the issuer matches on both sides and only Claude Code fails, it is not a trust
  problem; run `claude --debug` inside the container.

A single `rehash: warning: skipping ca-certificates.crt, it does not contain exactly one
certificate` line at startup is normal Debian `update-ca-certificates` output, not a failure.
It appears only when anchors were passed through, and confirms the rebuild ran.

**USB devices not accessible:**
- USB passthrough only works on Linux
- On macOS, USB device access from containers is not supported
- On Linux: ensure USB devices are connected before starting the container
- On Linux: check host permissions on `/dev/bus/usb`
- May require running podman with additional privileges on Linux

## Supported Use Cases

This container is ideal for:
- AI-assisted development with Claude Code or GitHub Copilot
- Multi-language projects (Go + TypeScript/Node.js)
- Safe experimentation with AI code generation
- Isolated build and test environments
- Cross-referencing multiple codebases safely
- Hardware/USB development projects

**Use `localfull` for:**
- Java/JVM development
- Atlassian CLI integration (Jira, Confluence)
- Documentation generation (Marp, Mermaid, Hugo)
- Projects requiring multiple Node.js versions

## License Considerations

This project uses Podman instead of Docker to avoid Docker Desktop licensing requirements for commercial use. Podman is fully open-source and compatible with Docker images and commands.

## Contributing

When modifying the container:
1. Test builds on both AMD64 and ARM64 if possible
2. Keep memory-intensive operations batched (see npm installs)
3. Update this README with new features
4. Maintain the security-first approach
