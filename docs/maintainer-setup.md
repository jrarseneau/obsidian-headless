# Maintainer setup: GitHub, Actions and GHCR

You do this once to publish the repo and image. After that, a push to `main` that touches the image publishes a new one.

## How the pieces fit

| Piece | Does | Runs when |
|---|---|---|
| `.github/workflows/build.yml` | Builds the image, smoke-tests it, pushes to `ghcr.io/<owner>/obsidian-headless` | Push to `main` touching `Dockerfile`, `entrypoint.sh`, `.dockerignore` or the workflow; weekly (Mon); manual. PRs build and test without pushing. |
| `.github/workflows/check-upstream.yml` | Opens an issue when npm has a newer `obsidian-headless` than the Dockerfile pins | Weekly (Mon); manual |
| `.github/dependabot.yml` | Opens PRs to update the GitHub Actions and the `node:22` base image | Weekly |

The workflows authenticate to GHCR with the built-in `GITHUB_TOKEN`. There are no passwords or secrets to create. Each workflow declares the permissions it needs, such as `packages: write`, so the repo's restrictive default is fine.

Docs-only changes (README, template, compose) don't trigger a rebuild.

## 1. One-time: tools on the Mac

```bash
xcode-select --install          # git, if `git --version` doesn't work yet
brew install gh                 # GitHub CLI
gh auth login                   # GitHub.com → HTTPS → "Login with a web browser"
                                # also offers to set up git credentials: say yes
git config --global user.name  "Your Name"     # if not set already
git config --global user.email "you@example.com"
```

## 2. One-time: create the repo and push

```bash
cd ~/Development/obsidian-headless
git init -b main
git add -A
git status                      # check: no .env, vault/, config/ or secrets/ listed
git commit -m "Initial commit"
gh repo create jrarseneau/obsidian-headless --public --source=. --remote=origin --push
```

The push runs **Build image** right away. Watch it:

```bash
gh run watch                    # or open the repo's Actions tab
```

**Web alternative:** on github.com, choose **New repository**, name it `obsidian-headless`, make it **Public**, and don't add a README, license or .gitignore. Then:

```bash
git remote add origin https://github.com/jrarseneau/obsidian-headless.git
git push -u origin main
```

## 3. One-time: make the image public

A package linked to a repo inherits the repo's access permissions, but not its visibility. So check it after the first build: if it's **private**, nobody can pull the image without logging in, including your Unraid server.

1. Go to github.com → your avatar → **Your profile → Packages → obsidian-headless**.
2. **Package settings** (right sidebar) → **Danger Zone → Change visibility → Public**.
3. On the same page, under **Manage Actions access**, check that `obsidian-headless` is listed with **Write**. It's added automatically because the image carries the repo's source label.

Test it from any machine that isn't logged in to ghcr.io:

```bash
docker pull ghcr.io/jrarseneau/obsidian-headless:latest
```

## 4. Recommended repo settings

- **Settings → Actions → General → Workflow permissions:** leave **"Read repository contents and packages permissions"**. The workflows request what they need.
- **Settings → Code security:** turn on **Dependabot alerts** (optional, free).

## Releasing a new obsidian-headless version

1. An issue appears: "obsidian-headless X.Y.Z is available".
2. Read the [upstream changelog](https://github.com/obsidianmd/obsidian-headless/blob/master/CHANGELOG.md). It's 0.x, so breaking changes are possible.
3. Edit `Dockerfile`: `ARG OBSIDIAN_HEADLESS_VERSION=X.Y.Z`.
4. Commit, push, and wait for **Build image** to go green. It publishes `:X.Y.Z`, `:latest` and `:sha-…`.
5. Close the issue, e.g. with `Closes #N` in the commit message.

Want to test first? Push to a branch and open a PR. The workflow builds and smoke-tests it without publishing.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Push step fails with `denied: permission_denied: write_package` | The package exists but the repo can't write to it. Go to **Package settings → Manage Actions access → Add repository** and give `obsidian-headless` **Write**. |
| Unraid / `docker pull` says `unauthorized` or `denied` | The package is still private. See step 3. |
| Build didn't run after a push | Only changes to `Dockerfile`, `entrypoint.sh`, `.dockerignore` or `build.yml` trigger it. Use **Actions → Build image → Run workflow** to force one. |
| Smoke test fails | Open the run log: each check prints what it expected. Fix, then push again. |
