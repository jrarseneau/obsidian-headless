# Obsidian Headless: the official Obsidian Sync command-line client in a small,
# locked-down container. No credentials, vault data or config are baked in.
#
# Published by GitHub Actions to ghcr.io/<owner>/obsidian-headless.
# Bump OBSIDIAN_HEADLESS_VERSION and push to release a new image tag.

FROM node:22-bookworm-slim

# obsidian-headless is pre-stable (0.x): breaking changes can land in any
# release, so pin it and bump deliberately.
ARG OBSIDIAN_HEADLESS_VERSION=0.0.14

LABEL org.opencontainers.image.title="obsidian-headless" \
      org.opencontainers.image.description="Unofficial container for the official Obsidian Headless sync client" \
      org.opencontainers.image.licenses="MIT"

RUN npm install --global --omit=dev "obsidian-headless@${OBSIDIAN_HEADLESS_VERSION}" \
 && npm cache clean --force \
 && ob --version \
 && node -e "require('/usr/local/lib/node_modules/obsidian-headless/node_modules/better-sqlite3')" \
 && mkdir -p /vault /config \
 # Default owner matches Unraid's nobody:users. Any uid works when you bind
 # mount your own folders and set the container user.
 && chown 99:100 /vault /config

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0555 /usr/local/bin/entrypoint.sh

# ob keeps its state under $XDG_CONFIG_HOME/obsidian-headless on Linux:
#   sync/<vaultId>/config.json  <- includes the derived end-to-end encryption key
#   sync/<vaultId>/state.db, sync.log
ENV XDG_CONFIG_HOME=/config \
    HOME=/tmp \
    NODE_ENV=production \
    VAULT_PATH=/vault \
    OBSIDIAN_CONFIG_DIR=.obsidian

USER 99:100
WORKDIR /vault

# While `ob sync --continuous` runs, it refreshes the mtime of its lock
# directory every second, so a fresh mtime means the sync process is alive.
HEALTHCHECK --interval=60s --timeout=10s --start-period=120s --retries=3 \
  CMD node -e "const p=process.env.VAULT_PATH+'/'+process.env.OBSIDIAN_CONFIG_DIR+'/.sync.lock';process.exit(Date.now()-require('fs').statSync(p).mtimeMs<30000?0:1)"

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
