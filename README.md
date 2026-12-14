# obsidian-headless

A small, locked-down container for the official [Obsidian Headless](https://obsidian.md/help/headless) client. It keeps an Obsidian Sync vault continuously synced on a server, with no desktop app. Use it to give backups, scripts or automations a live copy of your vault.

Ready-made setups for **Unraid** (template) and **Docker Compose**.

> **Unofficial.** This project only packages Obsidian's own `obsidian-headless` npm client. It is not affiliated with or endorsed by Obsidian. You need an active [Obsidian Sync](https://obsidian.md/sync) subscription.

## Features

- **Continuous sync** with `ob sync --continuous`, restarted automatically.
- **Never touches your settings.** Config sync is forced **off** at every start, and the container refuses to run if it isn't. Nothing in `.obsidian/` moves in either direction.
- **Safe first run.** It starts in `pull-only` mode (download only) and refuses to set up into a folder that already has notes.
- **Credentials stay out of the image and the vault.** The auth token and encryption password are read from mounted files. The password goes to the client on stdin, never in a command line visible to `ps`.
- **Locked down:**
  - non-root
  - read-only root filesystem
  - all Linux capabilities dropped
  - `no-new-privileges`
  - no ports
  - a healthcheck that confirms the sync process is alive
- **Kept current.** Images are rebuilt weekly for base-image security patches, and an issue opens automatically when a new `obsidian-headless` is released.

Image: `ghcr.io/jrarseneau/obsidian-headless`

| Tag | Meaning |
|---|---|
| `latest` | Newest build from `main` |
| `0.0.14` (etc.) | The `obsidian-headless` version inside. Pin this to control upgrades. |
| `sha-<commit>` | One exact build |

---

## 1. Credentials

You need two things, created once:

1. **Auth token** (`auth_token` file). Instead of storing your Obsidian password, the container uses a login token. Create it with the image's built-in `login` command, which prompts for your email, password and 2FA code and writes only the token to a file.
2. **End-to-end encryption password** (`e2ee_password` file). Only needed if your remote vault uses end-to-end encryption, and only on the very first run. After setup succeeds, empty the file.

> Don't run `ob logout` with this token anywhere. That revokes it, and sync stops until you create a new one.

## 2a. Install on Unraid

In the Unraid terminal:

```bash
B=/mnt/user/appdata/obsidian-headless     # or a pool path, e.g. /mnt/cache/appdata/obsidian-headless
mkdir -p $B/vault $B/config $B/secrets
chown -R 99:100 $B && chmod 700 $B/config $B/secrets

# Auth token: interactive login. Only the token is saved.
docker run --rm -it --user 99:100 -v $B/secrets:/out ghcr.io/jrarseneau/obsidian-headless login

# Encryption password. Typed without echo and kept out of shell history (works in bash and zsh).
# For a vault without end-to-end encryption, just press Enter.
printf 'E2EE password: '; stty -echo; IFS= read -r P; stty echo; echo
printf '%s' "$P" > $B/secrets/e2ee_password && unset P
chown 99:100 $B/secrets/* && chmod 400 $B/secrets/*

# Install the template
wget -O /boot/config/plugins/dockerMan/templates-user/my-obsidian-headless.xml \
  https://raw.githubusercontent.com/jrarseneau/obsidian-headless/main/unraid/obsidian-headless.xml
```

Then go to **Docker → Add Container → Template → obsidian-headless** (under User templates):

1. Set **Remote vault**. To see your vaults' exact names, run:
   `docker run --rm --user 99:100 -v $B/secrets:/s:ro -e OBSIDIAN_AUTH_TOKEN_FILE=/s/auth_token ghcr.io/jrarseneau/obsidian-headless ob sync-list-remote`
2. Adjust the paths if you used something other than the default.
3. Leave **Sync mode** on `pull-only`.
4. Click **Apply**.

Continue with [First run](#3-first-run-pull-only-then-both-ways).

Tips:

- **Pool path:** a pool path such as `/mnt/cache/appdata/...` gives more reliable change detection than `/mnt/user/...`, because the client's file watchers then bypass Unraid's FUSE layer.
- **Log rotation:** turn on Docker log rotation under **Settings → Docker** if it isn't already.

## 2b. Install with Docker Compose

```bash
git clone https://github.com/jrarseneau/obsidian-headless.git && cd obsidian-headless
cp .env.example .env            # set OBSIDIAN_VAULT, PUID/PGID (your `id -u` / `id -g`)
mkdir -p vault config secrets && chmod 700 config secrets

# Auth token: interactive login. Only the token is saved.
docker run --rm -it --user "$(id -u):$(id -g)" -v "$PWD/secrets:/out" \
  ghcr.io/jrarseneau/obsidian-headless login

# Encryption password (works in bash and zsh). For a vault without end-to-end encryption, just press Enter.
printf 'E2EE password: '; stty -echo; IFS= read -r P; stty echo; echo
printf '%s' "$P" > secrets/e2ee_password && unset P
chmod 400 secrets/*

# Your vaults' exact names:
docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/secrets:/s:ro" \
  -e OBSIDIAN_AUTH_TOKEN_FILE=/s/auth_token ghcr.io/jrarseneau/obsidian-headless ob sync-list-remote

docker compose up -d && docker compose logs -f
```

You only need `compose.yaml` and `.env.example`, so cloning is optional.

## 3. First run: pull-only, then both ways

On start the log should show `Sync mode: pull-only`, `Configs: none (config syncing disabled)` and your device name. Then the initial download runs.

**While in `pull-only`, check:**

1. **Note counts match.** Run in the vault folder on a desktop and on the server: `find . -name '*.md' -not -path './.*' | wc -l`
2. **No settings came down.** `ls -A <vault>/.obsidian` shows only `.sync.lock`.
3. **Desktop → server works.** Create `_headless-test/scratch.md` in Obsidian on a desktop. It should appear on the server within seconds.
4. **Server → desktop is blocked.** Run `docker exec obsidian-headless sh -c 'echo test > /vault/_headless-test/server-only.md'`. It must **not** appear on your desktops. Then delete it: `docker exec obsidian-headless rm /vault/_headless-test/server-only.md`. Do this **before** switching modes, or the next step will upload it.

**Switch to two-way sync.** Set **Sync mode** / `SYNC_MODE` to `bidirectional` and restart the container (Unraid: edit and **Apply**; Compose: edit `.env`, then `docker compose up -d`).

1. **Server → desktop works now.** Run `docker exec obsidian-headless sh -c 'echo "from server" >> /vault/_headless-test/scratch.md'`. The change should show on your desktops.
2. **Deletes go both ways.** Delete a file on each side and confirm it disappears on the other.
3. **Device name shows up.** In Obsidian, **Sync version history** for the scratch note lists your device name.
4. **Restart is clean.** After `docker restart obsidian-headless`, the container is `healthy` within about 2 minutes.

**Clean up:**

- Delete `_headless-test/`.
- **Empty the password file**: `: > <secrets>/e2ee_password`. Keep the file and its mapping; empty is fine.

## Configuration

| Variable | Default | Notes |
|---|---|---|
| `OBSIDIAN_VAULT` | *(required)* | Remote vault name or ID |
| `SYNC_MODE` | `pull-only` | `pull-only`, `bidirectional`, `mirror-remote` (download only, reverts local changes) |
| `DEVICE_NAME` | `obsidian-headless` | Shown in Sync version history |
| `CONFLICT_STRATEGY` | `merge` | or `conflict` (keep both versions) |
| `FILE_TYPES` | *(blank)* | Blank = `image,audio,pdf,video`. Add `unsupported` to sync all other types too. |
| `EXCLUDED_FOLDERS` | *(blank)* | Comma-separated |
| `OBSIDIAN_AUTH_TOKEN_FILE` | `/run/secrets/obsidian_auth_token` | Or set `OBSIDIAN_AUTH_TOKEN` directly (less private) |
| `OBSIDIAN_E2EE_PASSWORD_FILE` | `/run/secrets/obsidian_e2ee_password` | Read on first run only |
| `ALLOW_NONEMPTY_SETUP` | `0` | `1` lets first-time setup merge into a folder that already has notes |
| `OBSIDIAN_CONFIG_DIR` | `.obsidian` | Only if your vault uses a different config folder |
| `TZ` | `UTC` | Log timestamps |

| Mount | Purpose |
|---|---|
| `/vault` | The vault (read-write) |
| `/config` | Sync state: `obsidian-headless/sync/<vaultId>/{config.json,state.db,sync.log}` |

Commands (append to `docker run ... ghcr.io/jrarseneau/obsidian-headless`):

| Command | Does |
|---|---|
| *(none)* | Continuous sync |
| `login` | Interactive login. Writes the token to `/out/auth_token`. Needs `-it`. |
| `ob <args>` | Any `ob` command with the token loaded, e.g. `ob sync-list-remote` |

## Security notes

- **The encryption password is not stored.** First-time setup derives a key from it and saves that key in `/config/obsidian-headless/sync/<vaultId>/config.json` (mode 600). That key can decrypt the vault, so protect `/config`, and any backups of it, like the password itself.
- **Token and password are mounted, not set as environment variables.** `docker inspect` shows only the file paths.
- **Your vault is plaintext on the server**, like on any desktop. Back it up and protect it accordingly.
- **The client never syncs top-level dot paths** such as `.git/`, `.trash/` or `.gitignore`. You can keep a local-only git history in the vault folder on the server and it won't spread to your other devices.

## Operations

- **Logs:** `docker logs obsidian-headless`, plus the client's own `sync.log` under `/config`. That file is rotated at 20 MB on start.
- **Updates:** the image is rebuilt weekly with base-image patches. Unraid shows "update ready", and Compose users run `docker compose pull && docker compose up -d`. To upgrade `obsidian-headless` only when you choose, pin a version tag.
- **Re-link from scratch:**
  1. Stop the container.
  2. Delete `/config/obsidian-headless/sync/<vaultId>/` and empty the vault folder.
  3. Put the encryption password back in its file.
  4. Start the container.
- **"Another sync instance is already running":** it clears by itself after a few seconds. The client's lock goes stale 5 s after a crash, and the entrypoint waits for that.

## Building it yourself

```bash
docker build -t obsidian-headless .
docker build --build-arg OBSIDIAN_HEADLESS_VERSION=0.0.14 -t obsidian-headless:0.0.14 .
```

Maintainers: see [docs/maintainer-setup.md](docs/maintainer-setup.md) for the GitHub side (Actions, GHCR, releases).

## License

[MIT](LICENSE) for the files in this repository. The `obsidian-headless` client inside the image is Obsidian's own software, distributed under its own terms.
