#!/bin/bash
set -e

HOST_UID=${HOST_UID:-1000}
HOST_GID=${HOST_GID:-1000}
HOST_USER=${HOST_USER:-developer}

# Remap the developer user's UID/GID to match the host user so that files
# written to bind-mounted volumes have the correct ownership on the host.
if [ "$(id -u)" = "0" ]; then
    # If the host user's home differs from /home/developer, symlink it so that
    # any absolute paths baked into config files (e.g. plugin JSON) resolve correctly.
    if [ -n "$HOST_HOME" ] && [ "$HOST_HOME" != "/home/developer" ]; then
        mkdir -p "$(dirname "$HOST_HOME")"
        ln -sfn /home/developer "$HOST_HOME"
    fi

    if [ "$HOST_GID" != "1000" ]; then
        # Check if the target GID already exists
        if ! getent group "$HOST_GID" >/dev/null 2>&1; then
            groupmod -g "$HOST_GID" developer
        else
            echo "Note: GID $HOST_GID already exists in container, using existing group" >&2
            # Delete the developer group and add developer user to the existing group
            groupdel developer 2>/dev/null || true
            usermod -g "$HOST_GID" developer
        fi
    fi
    if [ "$HOST_UID" != "1000" ]; then
        usermod -u "$HOST_UID" developer

        # Chown only files/dirs that exist in the image, not bind mounts
        # This avoids errors on read-only mounts like bin/, mounts, etc.
        chown "$HOST_UID:$HOST_GID" /home/developer 2>/dev/null || true

        for item in .bashrc .profile .bash_logout .bash_history .inputrc .config .cache .local .ssh .gnupg; do
            if [ -e "/home/developer/$item" ]; then
                chown -R "$HOST_UID:$HOST_GID" "/home/developer/$item" 2>/dev/null || true
            fi
        done
    fi

    # Rename the login and point its home field at the host's home path so that
    # anything generated inside the container (whoami, $USER, $HOME, ~) matches the
    # host and stays valid when the same artifacts run on the host. The physical
    # directory stays at /home/developer (no usermod -m), which the HOST_HOME symlink
    # above already backs, so bind mounts and baked-in GOPATH/PATH keep resolving.
    if [ "$HOST_USER" != "developer" ]; then
        groupmod -n "$HOST_USER" developer 2>/dev/null || true
        usermod -l "$HOST_USER" -d "$HOST_HOME" developer 2>/dev/null || true
        # The image grants NOPASSWD sudo to 'developer'; re-grant it under the new
        # login name or sudo (used by the non-root fallback branch) would break.
        echo "$HOST_USER ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/localdev
    fi

    # The launcher bind-mounts the host's extra trust anchors read-only over
    # /usr/local/share/ca-certificates. Rebuilding the system bundle is what makes
    # curl, git and the Go toolchain accept them; the launcher separately points
    # NODE_EXTRA_CA_CERTS at the same rebuilt file for the Node/Bun runtimes.
    # update-ca-certificates is in /usr/sbin, which is not on the developer PATH.
    if [ "${REFRESH_CA_CERTS:-}" = "1" ]; then
        /usr/sbin/update-ca-certificates >/dev/null
    fi

    export HOME="${HOST_HOME:-/home/developer}"
    exec gosu "$HOST_USER" "$@"
else
    # Running as non-root (e.g. --userns=keep-id). Create the host-home symlink
    # with sudo so that absolute paths baked into config files resolve correctly.
    if [ -n "$HOST_HOME" ] && [ "$HOST_HOME" != "/home/developer" ] && [ ! -e "$HOST_HOME" ]; then
        sudo mkdir -p "$(dirname "$HOST_HOME")" 2>/dev/null || true
        sudo ln -sfn /home/developer "$HOST_HOME" 2>/dev/null || true
    fi

    # Same trust-anchor rebuild as the root branch; /etc/ssl/certs is root-owned,
    # so it needs the NOPASSWD sudo the image grants this user.
    if [ "${REFRESH_CA_CERTS:-}" = "1" ]; then
        sudo /usr/sbin/update-ca-certificates >/dev/null
    fi

    exec "$@"
fi
