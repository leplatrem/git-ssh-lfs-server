#!/bin/sh
# Prepare a rootless sshd, then create the bare repositories on first boot.
set -eu

# sshd will not load a host key that is group- or world-readable, and Kubernetes
# mounts secrets 0644, so take a private copy on every start.
install -d -m 0700 /tmp/ssh
install -m 0600 /etc/ssh/host-keys/ssh_host_ed25519_key /tmp/ssh/ssh_host_ed25519_key

# GIT_REPOS is a space-separated list of names.
for repo in ${GIT_REPOS:-}; do
    if [ ! -d "/mnt/repos/${repo}.git" ]; then
        echo "creating bare repository ${repo}.git"
        git init --bare --initial-branch=main "/mnt/repos/${repo}.git"
    fi
done

exec /usr/sbin/sshd -D -e -f /etc/ssh/sshd_config
