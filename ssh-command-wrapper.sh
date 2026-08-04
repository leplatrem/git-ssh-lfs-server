#!/bin/sh
set -eu

# sshd ForceCommand target: allowlist the git commands and pin every repository
# path under /mnt/repos. git-shell would do the first part, but its command list is
# fixed and excludes git-lfs-transfer, which we may want to add later.
# shellcheck disable=SC2086  # deliberate word splitting of the client command line
set -- ${SSH_ORIGINAL_COMMAND:-}

case "${1:-}" in
    git-upload-pack|git-receive-pack|git-upload-archive|git-lfs-transfer) ;;
    *)
        echo "refused: ${1:-<no command>} is not allowed" >&2
        exit 1
        ;;
esac
command=$1
shift

# git quotes the repository path. Strip the quotes and make it relative.
repo=$(printf '%s' "${1:-}" | tr -d "'\"" | sed 's|^/*||')
shift || true
case "$repo" in
    "" | *..*)
        echo "refused: bad repository path" >&2
        exit 1
        ;;
esac

# git's enter_repo() accepts "name" for a bare "name.git", but git-lfs-transfer
# stats the path literally and fails. Resolve the suffix here so a remote URL
# without ".git" works for both.
path=/mnt/repos/$repo
if [ ! -d "$path" ] && [ -d "$path.git" ]; then
    path=$path.git
fi

exec "$command" "$path" "$@"
