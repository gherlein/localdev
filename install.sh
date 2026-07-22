#!/bin/bash
# Quick installer for localdev launcher scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/gherlein/localdev/main/install.sh | bash

set -e

REPO_URL="https://raw.githubusercontent.com/gherlein/localdev/main"
INSTALL_DIR="${HOME}/bin"
SCRIPTS=("localdev" "localdevnet" "localfull" "localdevpull" "localdev-mounts.sh")

echo "Installing localdev launcher scripts to ${INSTALL_DIR}..."

# Create install directory if it doesn't exist
mkdir -p "${INSTALL_DIR}"

# Download each script
for script in "${SCRIPTS[@]}"; do
    echo "Downloading ${script}..."
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "${REPO_URL}/${script}" -o "${INSTALL_DIR}/${script}"
    elif command -v wget >/dev/null 2>&1; then
        wget -q "${REPO_URL}/${script}" -O "${INSTALL_DIR}/${script}"
    else
        echo "Error: Neither curl nor wget found. Please install one and try again."
        exit 1
    fi
    chmod +x "${INSTALL_DIR}/${script}"
    echo "  ✓ Installed ${INSTALL_DIR}/${script}"
done

# The mount-file template is data, not an executable, so it is downloaded here
# (no chmod +x). `localdev init` copies it into a project as .localdev-mounts.toml.
echo "Downloading localdev-mounts.toml.example..."
if command -v curl >/dev/null 2>&1; then
    curl -fsSL "${REPO_URL}/localdev-mounts.toml.example" -o "${INSTALL_DIR}/localdev-mounts.toml.example"
elif command -v wget >/dev/null 2>&1; then
    wget -q "${REPO_URL}/localdev-mounts.toml.example" -O "${INSTALL_DIR}/localdev-mounts.toml.example"
fi
echo "  ✓ Installed ${INSTALL_DIR}/localdev-mounts.toml.example"

echo ""
echo "Installation complete!"
echo ""
echo "Launcher scripts installed to ${INSTALL_DIR}/"
echo ""

# Check if ~/bin is in PATH
if [[ ":$PATH:" != *":${INSTALL_DIR}:"* ]]; then
    echo "⚠️  Note: ${INSTALL_DIR} is not in your PATH"
    echo ""
    echo "Add this to your ~/.bashrc or ~/.zshrc:"
    echo "  export PATH=\"\${HOME}/bin:\${PATH}\""
    echo ""
fi

echo "Pull the container images:"
echo "  localdevpull"
echo ""
echo "Then run:"
echo "  localdev"
echo ""
echo "To update to the latest container images in the future, run:"
echo "  localdevpull"
echo ""
