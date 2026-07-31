# Minimal git + LFS server over SSH

A small container that serves bare Git repositories over SSH, including Git LFS
objects via the [pure SSH LFS protocol](https://github.com/git-lfs/git-lfs/blob/main/docs/proposals/ssh_adapter.md)
(no HTTP endpoint, no separate LFS server, no tokens).

- `alpine` + `openssh-server` + `git` + `git-lfs`
- [`charmbracelet/git-lfs-transfer`](https://github.com/charmbracelet/git-lfs-transfer) as the LFS backend
- Runs rootless as uid `10001`, listens on port `2222`
- Public-key authentication only; every client logs in as the `git` user
- A `ForceCommand` wrapper allowlists `git-upload-pack`, `git-receive-pack`,
  `git-upload-archive` and `git-lfs-transfer`, and pins every repository path
  under `/mnt/repos`

## Layout

| Path inside the container | What it is | How to provide it |
| --- | --- | --- |
| `/etc/ssh/host-keys/ssh_host_ed25519_key` | SSH **host** key (server identity) | read-only mount |
| `/etc/ssh/authorized_keys/authorized_keys` | Public keys of allowed **clients** | read-only mount |
| `/mnt/repos` | Bare repositories and their LFS objects | writable volume |
| `$GIT_REPOS` | Space-separated repo names, created on boot if missing | env var |

## 1. Build

```sh
docker build -t git-ssh-lfs-server .
```

## 2. Generate the SSH host key

This is the server's own identity that the fingerprint clients will pin in
`known_hosts`. Generate it **once** and keep it, replacing it would make
every client fail with `REMOTE HOST IDENTIFICATION HAS CHANGED`.

```sh
mkdir -p host-keys
ssh-keygen -t ed25519 -N '' -C 'git-ssh-lfs-server' -f host-keys/ssh_host_ed25519_key
```

Only `ed25519` is used. `sshd_config` declares no other `HostKey`, and the
entrypoint fails if the file is absent.

> **Note:**
> `sshd` refuses to load a host key that is group- or world-readable. Kubernetes
> mounts secrets `0644`, so the entrypoint copies the key to `/tmp/ssh` with mode
> `0600` on every start; you do not need to fix permissions on the mount yourself.

## 3. Generate a client key and authorize it

On each client machine:

```sh
ssh-keygen -t ed25519 -C "$(whoami)@$(hostname)" -f ~/.ssh/git-ssh-lfs-server
```

Collect the **public** halves into a single `authorized_keys` file, one key per
line:

```sh
mkdir -p authorized_keys
cat ~/.ssh/git-ssh-lfs-server.pub >> authorized_keys/authorized_keys
```

The file must live in a **directory** that you mount, not be mounted as a bare
file. Mounting a directory also means you can update the file and restart the
container without rebuilding the image.

> **Note:**
> No `command=` or `restrict` options are needed in `authorized_keys`: the
> `ForceCommand` in `sshd_config` applies to every session regardless, and TTY,
> port forwarding, X11 and tunnelling are all disabled globally.

## 4. Run

```sh
mkdir -p repos
sudo chown 10001:10001 repos   # the container runs as uid 10001

docker run -d --name git-ssh-lfs-server \
  -p 2222:2222 \
  -e GIT_REPOS='myrepo otherrepo' \
  -v "$PWD/host-keys:/etc/ssh/host-keys:ro" \
  -v "$PWD/authorized_keys:/etc/ssh/authorized_keys:ro" \
  -v "$PWD/repos:/mnt/repos" \
  git-ssh-lfs-server
```

`GIT_REPOS='myrepo'` creates `/mnt/repos/myrepo.git` as a bare repository with
`main` as the initial branch, if it does not already exist. Existing
repositories are left untouched, so the variable is safe to keep across
restarts.

### docker compose

```yaml
services:
  git-ssh-lfs-server:
    build: .
    ports:
      - "2222:2222"
    environment:
      GIT_REPOS: "myrepo otherrepo"
    volumes:
      - ./host-keys:/etc/ssh/host-keys:ro
      - ./authorized_keys:/etc/ssh/authorized_keys:ro
      - ./repos:/mnt/repos
    restart: unless-stopped
```

## 5. Client setup

Add an entry to `~/.ssh/config`:

```
Host git-lfs
  HostName git.example.org
  Port 2222
  User git
  IdentityFile ~/.ssh/git-ssh-lfs-server
  IdentitiesOnly yes
```

Pin the host key, comparing the fingerprint with the one printed in step 2:

```sh
ssh-keyscan -p 2222 git.example.org >> ~/.ssh/known_hosts
```

Then use it like any Git remote:

```sh
git clone git-lfs:myrepo.git
# or, without the ssh config entry:
git clone ssh://git@git.example.org:2222/myrepo.git
```

LFS needs no extra configuration on the server side. Track files as usual and
push:

```sh
cd myrepo
git lfs track '*.psd'
git add .gitattributes big-file.psd
git commit -m 'add asset'
git push origin main
```

`git-lfs` 3.0 or newer is required on the client. It first tries
`git-lfs-authenticate` over SSH to discover an HTTP LFS endpoint; the wrapper
refuses that command, and `git-lfs` then falls back to the pure SSH protocol and
invokes `git-lfs-transfer`. Older clients only speak HTTP and will fail with an
LFS endpoint error.

To confirm the transfer path being used:

```sh
GIT_TRACE=1 GIT_TRANSFER_TRACE=1 git lfs push origin main
```

## Usage caveats

This is a deliberately minimal server.

**No per-repository or per-user authorization.** Every key in
`authorized_keys` can read *and write* every repository.

**Revocation requires a restart.** Removing a key from `authorized_keys` takes
effect for new connections once the mount propagates. Restart the pod when a key
must be revoked promptly.

**The repository path is word-split.** Repository names containing spaces do
not work. Keep them to plain `[A-Za-z0-9._-]`.

**Single writer only.** There is no locking or coordination between replicas.
Run exactly one instance per volume. Concurrent `git-receive-pack` or
`git-lfs-transfer` processes from separate pods on a shared filesystem can
corrupt the repository.

**No garbage collection, quota or backups.** Nothing prunes unreferenced LFS
objects or packs repositories. `/mnt/repos` grows until the volume is full, at
which point pushes fail. Schedule `git gc` and back the volume up yourself.

**No rate limiting or brute-force protection.** Password authentication is off,
so this matters less, but the port is unauthenticated-reachable. Do not expose
`2222` to the public internet without a firewall or network policy in front of
it.

**`git-lfs-transfer` is unpinned.** The Dockerfile installs `@latest` at build
time, so two builds of the same commit can contain different versions. Pin a tag
if you need reproducible images.

**`StrictModes no`.** Required for secret mounts, but it also means `sshd` will
not warn you about over-permissive key files. Keep the mounts read-only.

## License

[CC0 1.0 Universal](LICENSE)
