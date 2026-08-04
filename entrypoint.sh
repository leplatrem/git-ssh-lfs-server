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

# A fresh repository has HEAD pointing at the branch it was initialised with. If
# the first push used a different branch name, HEAD still names a ref that does
# not exist and clients clone an empty worktree with "remote HEAD refers to
# nonexistent ref". Repoint HEAD at a real branch, preferring main or master.
for dir in /mnt/repos/*.git; do
    [ -d "$dir" ] || continue
    if ! git -C "$dir" rev-parse --verify --quiet HEAD >/dev/null 2>&1; then
        branch=$(git -C "$dir" for-each-ref --format='%(refname)' --count=1 \
            refs/heads/main refs/heads/master)
        [ -n "$branch" ] || branch=$(git -C "$dir" for-each-ref \
            --format='%(refname)' --count=1 refs/heads/)
        if [ -n "$branch" ]; then
            echo "${dir##*/}: pointing HEAD at ${branch#refs/heads/}"
            git -C "$dir" symbolic-ref HEAD "$branch"
        fi
    fi
done

exec /usr/sbin/sshd -D -e -f /etc/ssh/sshd_config
