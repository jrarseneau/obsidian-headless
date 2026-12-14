#!/usr/bin/env bash
# Entrypoint for the obsidian-headless container.
#
#   (no args) | sync   Continuous sync (the normal mode).
#   login              Interactive Obsidian login. Writes the auth token to
#                      /out/auth_token (mount a folder there). Needs `-it`.
#   ob <args...>       Run any ob command with the token loaded, e.g.
#                      `ob sync-list-remote` or `ob sync-status --path /vault`.
#   anything else      exec'd as-is (debugging).
#
# Sync mode:
#  1. Load secrets from *_FILE paths (mounted files) or plain env vars.
#  2. First run only: link the vault folder to the remote vault (`ob sync-setup`).
#     The end-to-end encryption password goes in on stdin, never on a command line.
#  3. Every start: enforce sync settings (mode, config sync OFF, device name).
#  4. exec `ob sync --continuous` in the foreground.
set -euo pipefail

log() { printf '[entrypoint] %s\n' "$*"; }
die() { printf '[entrypoint] ERROR: %s\n' "$*" >&2; exit 1; }

VAULT_PATH="${VAULT_PATH:-/vault}"
SYNC_MODE="${SYNC_MODE:-pull-only}"            # pull-only | bidirectional | mirror-remote
CONFLICT_STRATEGY="${CONFLICT_STRATEGY:-merge}" # merge | conflict
DEVICE_NAME="${DEVICE_NAME:-obsidian-headless}"
CONFIG_DIR="${OBSIDIAN_CONFIG_DIR:-.obsidian}"
OB_STATE_DIR="${XDG_CONFIG_HOME:-/config}/obsidian-headless"
LOCK_DIR="${VAULT_PATH}/${CONFIG_DIR}/.sync.lock"

# Read VAR from the file named by VAR_FILE if set, otherwise from VAR itself.
read_secret() {
  local var="$1" file_var="${1}_FILE" file val=""
  file="${!file_var:-}"
  if [[ -n "$file" ]]; then
    [[ -f "$file" && -r "$file" ]] || die "$file_var=$file is missing or not readable by uid $(id -u). Check the host file's owner and mode."
    val="$(<"$file")"
  else
    val="${!var:-}"
  fi
  printf '%s' "${val%$'\r'}"   # tolerate a Windows line ending
}

load_token() {
  OBSIDIAN_AUTH_TOKEN="$(read_secret OBSIDIAN_AUTH_TOKEN)"
  [[ -n "$OBSIDIAN_AUTH_TOKEN" ]] || die "No auth token. Set OBSIDIAN_AUTH_TOKEN_FILE (preferred) or OBSIDIAN_AUTH_TOKEN. Get one with the 'login' command."
  export OBSIDIAN_AUTH_TOKEN   # ob reads this env var natively
  unset OBSIDIAN_AUTH_TOKEN_FILE
}

# ------------------------------------------------------------ subcommands
cmd_login() {
  local out="${TOKEN_OUT:-/out/auth_token}" tmp
  [[ -t 0 ]] || die "login is interactive: run with 'docker run -it ...'."
  [[ -d "$(dirname "$out")" && -w "$(dirname "$out")" ]] \
    || die "$(dirname "$out") is not a writable mount. Add e.g. -v /path/to/secrets:/out and make it writable by uid $(id -u)."
  tmp="$(mktemp -d)"
  XDG_CONFIG_HOME="$tmp" ob login
  [[ -s "$tmp/obsidian-headless/auth_token" ]] || die "Login did not produce a token."
  ( umask 077; cp "$tmp/obsidian-headless/auth_token" "$out" )
  chmod 0400 "$out"
  rm -rf "$tmp"
  log "Token written to $out (mode 0400). Never run 'ob logout' with it: that revokes it."
}

case "${1:-sync}" in
  sync) ;;
  login) cmd_login; exit 0 ;;
  ob) shift; load_token; exec ob "$@" ;;
  *) exec "$@" ;;
esac

# ------------------------------------------------------------------ sanity
[[ -d "$VAULT_PATH" ]] || die "$VAULT_PATH does not exist. Is the vault folder mounted?"
[[ -w "$VAULT_PATH" ]] || die "$VAULT_PATH is not writable by uid $(id -u). chown the host folder to the container user."
[[ -w "${XDG_CONFIG_HOME:-/config}" ]] || die "${XDG_CONFIG_HOME:-/config} is not writable by uid $(id -u)."
[[ -n "${OBSIDIAN_VAULT:-}" ]] || die "Set OBSIDIAN_VAULT to the remote vault name or ID."
load_token

# --------------------------------------------------------- first-run setup
if ob sync-status --path "$VAULT_PATH" --json >/dev/null 2>&1; then
  log "Vault already linked at $VAULT_PATH. Skipping setup."
else
  log "No sync configuration for $VAULT_PATH. Running first-time setup."

  # Refuse to merge into a folder that already has notes unless explicitly
  # allowed. Dot paths are ignored, because ob never syncs top-level dot paths.
  if [[ -n "$(find "$VAULT_PATH" -mindepth 1 -maxdepth 1 ! -name '.*' -print -quit)" ]] \
     && [[ "${ALLOW_NONEMPTY_SETUP:-0}" != "1" ]]; then
    die "$VAULT_PATH is not empty. Start from an empty folder, or set ALLOW_NONEMPTY_SETUP=1 to merge."
  fi

  E2EE_PASSWORD="$(read_secret OBSIDIAN_E2EE_PASSWORD)"
  # With no TTY, ob reads the password from stdin. That keeps it out of the
  # process list (visible to `ps` on the host). Vaults with standard (managed)
  # encryption get their key from the server, so an empty password is fine.
  if ! printf '%s' "$E2EE_PASSWORD" | ob sync-setup \
        --vault "$OBSIDIAN_VAULT" \
        --path "$VAULT_PATH" \
        --device-name "$DEVICE_NAME" \
        --config-dir "$CONFIG_DIR"; then
    unset E2EE_PASSWORD
    die "ob sync-setup failed (wrong vault name, bad token, or wrong encryption password)."
  fi
  unset E2EE_PASSWORD
  log "Setup complete. The encryption password is no longer needed. Empty its file now."
fi
unset OBSIDIAN_E2EE_PASSWORD OBSIDIAN_E2EE_PASSWORD_FILE 2>/dev/null || true

# ----------------------------------------------- enforce settings each start
# --configs "" turns config syncing OFF: nothing in .obsidian is uploaded or
# downloaded, so this client never touches your devices' settings.
cfg_args=(
  --path "$VAULT_PATH"
  --mode "$SYNC_MODE"
  --conflict-strategy "$CONFLICT_STRATEGY"
  --configs ""
  --device-name "$DEVICE_NAME"
)
# Passed only when non-empty: Unraid sends blank template fields as empty vars.
[[ -n "${EXCLUDED_FOLDERS:-}" ]] && cfg_args+=(--excluded-folders "$EXCLUDED_FOLDERS")
[[ -n "${FILE_TYPES:-}" ]] && cfg_args+=(--file-types "$FILE_TYPES")
ob sync-config "${cfg_args[@]}" >/dev/null || die "ob sync-config failed."

# Belt and braces: confirm config sync is really off before syncing.
if ! ob sync-status --path "$VAULT_PATH" --json | node -e '
  let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{
    const c=JSON.parse(s);process.exit(Array.isArray(c.configs)&&c.configs.length===0?0:1)})'; then
  die "Config sync is not disabled. Refusing to start."
fi

# ------------------------------------------------------------------ hygiene
# A container killed hard leaves a lock that goes stale after 5 s. Wait that
# out instead of crash-looping on "Another sync instance is already running".
if [[ -d "$LOCK_DIR" ]]; then
  log "Found an existing lock. Waiting 6 s for it to go stale."
  sleep 6
fi

# ob appends to sync.log forever. Keep one rotated copy.
find "$OB_STATE_DIR/sync" -name sync.log -size +20M -exec mv -f {} {}.1 \; 2>/dev/null || true

log "Starting continuous sync: mode=$SYNC_MODE device=$DEVICE_NAME configs=none"
exec ob sync --path "$VAULT_PATH" --continuous
