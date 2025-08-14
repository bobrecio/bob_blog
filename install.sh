#!/usr/bin/env bash
# Setup Hugo + Obsidian + Git pipeline on Ubuntu
# ------------------------------------------------
# What this does:
# 1) Installs prerequisites (git, rsync) and Hugo/Obsidian (snap by default)
# 2) Creates an Obsidian vault with posts/images folders
# 3) Creates a Hugo site with a theme (as a git submodule)
# 4) Writes a minimal hugo.toml
# 5) Adds a sync script to copy notes/images into Hugo
# 6) (Optional) Initializes/pushes to a GitHub repo
# 7) (Optional) Adds a GitHub Pages workflow for automatic deploys
#
# Usage:
#   Edit the variables below OR pass them as env vars, e.g.:
#   VAULT_DIR=~/notes SITE_DIR=~/myblog GITHUB_REPO="https://github.com/you/repo.git" ./setup_hugo_obsidian.sh
#
# Requirements: Ubuntu 22.04+ with sudo privileges.

set -euo pipefail

# ----------------------------- Config: tweak as needed -----------------------------
VAULT_DIR="${VAULT_DIR:-$HOME/vault}"                  # Obsidian vault root
SITE_DIR="${SITE_DIR:-$HOME/hugo-test-blog}"           # Hugo site folder
POSTS_SUBPATH="${POSTS_SUBPATH:-posts}"                # subfolder inside vault for posts
IMAGES_SUBPATH="${IMAGES_SUBPATH:-images}"             # subfolder inside vault for images

# Theme as a git submodule
THEME_REPO="${THEME_REPO:-https://github.com/rhazdon/hugo-theme-hello-friend-ng.git}"
THEME_NAME="${THEME_NAME:-hello-friend-ng}"

# Install choices (set to "true" or "false")
USE_SNAP_HUGO="${USE_SNAP_HUGO:-true}"                 # true=snap install hugo; false=apt
INSTALL_OBSIDIAN="${INSTALL_OBSIDIAN:-true}"           # install Obsidian via snap (or skip)

# GitHub integration (optional). Leave empty to skip remote/push.
GITHUB_REPO="${GITHUB_REPO:-}"                         # e.g. "https://github.com/you/your-repo.git"
DEFAULT_BRANCH="${DEFAULT_BRANCH:-main}"

# Create a sample first post?
CREATE_SAMPLE_POST="${CREATE_SAMPLE_POST:-true}"

# Create GitHub Pages workflow (Actions)?
CREATE_GH_PAGES_WORKFLOW="${CREATE_GH_PAGES_WORKFLOW:-false}"

# -----------------------------------------------------------------------------------

log() { echo -e "\033[1;32m[+] $*\033[0m"; }
warn() { echo -e "\033[1;33m[!] $*\033[0m"; }
err() { echo -e "\033[1;31m[✗] $*\033[0m" >&2; }

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || { err "Missing command: $1"; return 1; }
}

install_prereqs() {
  log "Installing prerequisites (git, rsync)..."
  sudo apt update
  sudo apt install -y git rsync
}

install_hugo() {
  if $USE_SNAP_HUGO; then
    log "Installing Hugo via snap..."
    sudo snap install hugo
    # If your content lives on removable media, you can allow this:
    # sudo snap connect hugo:removable-media || true
  else
    log "Installing Hugo via apt (may not be latest)..."
    sudo apt update
    sudo apt install -y hugo
  fi
  require_cmd hugo
  log "Hugo version: $(hugo version)"
}

install_obsidian() {
  if $INSTALL_OBSIDIAN; then
    log "Installing Obsidian via snap..."
    sudo snap install obsidian --classic || warn "Obsidian snap install failed; skipping."
  else
    warn "Skipping Obsidian install (INSTALL_OBSIDIAN=false)."
  fi
}

create_vault() {
  log "Creating Obsidian vault structure at '$VAULT_DIR'..."
  mkdir -p "$VAULT_DIR/$POSTS_SUBPATH" "$VAULT_DIR/$IMAGES_SUBPATH"

  if $CREATE_SAMPLE_POST; then
    local post="$VAULT_DIR/$POSTS_SUBPATH/hello-world.md"
    if [[ ! -f "$post" ]]; then
      log "Writing sample post: $post"
      cat > "$post" <<'EOF'
---
title: Hello World!
date: 2025-08-14
draft: false
tags: [first-post, hello-world]
---

# Hello from Obsidian

This post will be synced into Hugo. Edit freely!
EOF
    fi
  fi
}

create_hugo_site() {
  if [[ -d "$SITE_DIR" && -f "$SITE_DIR/hugo.toml" ]]; then
    log "Hugo site appears to exist at '$SITE_DIR' — skipping creation."
  else
    log "Creating new Hugo site at '$SITE_DIR'..."
    mkdir -p "$SITE_DIR"
    hugo new site "$SITE_DIR"
  fi
}

init_git_and_theme() {
  cd "$SITE_DIR"

  if [[ ! -d .git ]]; then
    log "Initializing git repo..."
    git init
    git add .
    git commit -m "chore: init hugo site" || true
  fi

  if [[ ! -d "themes/$THEME_NAME" ]]; then
    log "Adding theme submodule: $THEME_NAME"
    git submodule add "$THEME_REPO" "themes/$THEME_NAME"
  else
    log "Theme '$THEME_NAME' already present — skipping."
  fi
}

write_hugo_config() {
  cd "$SITE_DIR"
  if [[ -f hugo.toml ]]; then
    warn "hugo.toml already exists — leaving it unchanged."
    return 0
  fi

  log "Writing minimal hugo.toml..."
  cat > hugo.toml <<EOF
baseURL = "http://localhost/"
title = "My Blog"
languageCode = "en-us"
theme = "$THEME_NAME"
pagination.pagerSize = 10

[params]
  homeSubtitle = "A simple and beautiful blog"

[taxonomies]
  category = "blog"
  tag = "tags"
  series = "series"

[languages]
  [languages.en]
    title = "Hello Friend NG"
    readOtherPosts = "Read other posts"

  [languages.en.params.logo]
    logoText = "hello friend ng"
    logoHomeLink = "/"

[[menu.main]]
  identifier = "blog"
  name = "Blog"
  url = "/posts"
EOF
  git add hugo.toml
  git commit -m "feat: add minimal hugo.toml" || true
}

write_sync_script_and_initial_sync() {
  cd "$SITE_DIR"
  log "Ensuring Hugo content/static folders exist..."
  mkdir -p "content/$POSTS_SUBPATH" "static/$IMAGES_SUBPATH"

  log "Writing sync helper script at '$SITE_DIR/script.sh'..."
  cat > script.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail
# Sync Obsidian vault content/images into Hugo tree
rsync -av --delete "$VAULT_DIR/$POSTS_SUBPATH/"  "$SITE_DIR/content/$POSTS_SUBPATH/"
rsync -av --delete "$VAULT_DIR/$IMAGES_SUBPATH/" "$SITE_DIR/static/$IMAGES_SUBPATH/"
echo "Sync complete. You can now run: hugo server -t $THEME_NAME -s $SITE_DIR"
EOF
  chmod +x script.sh
  git add script.sh
  git commit -m "chore: add sync script" || true

  log "Running initial sync..."
  ./script.sh

  git add content static
  git commit -m "content: initial sync from vault" || true
}

setup_github_remote_and_push() {
  cd "$SITE_DIR"
  if [[ -n "$GITHUB_REPO" ]]; then
    log "Configuring GitHub remote: $GITHUB_REPO"
    if git remote get-url origin >/dev/null 2>&1; then
      warn "Remote 'origin' already set — leaving as-is."
    else
      git remote add origin "$GITHUB_REPO"
    fi
    git branch -M "$DEFAULT_BRANCH" || true
    log "Pushing initial branch '$DEFAULT_BRANCH' to GitHub..."
    git push -u origin "$DEFAULT_BRANCH" || warn "Initial push failed. Check credentials/repo permissions."
  else
    warn "GITHUB_REPO is empty — skipping remote/push."
  fi
}

create_gh_pages_workflow() {
  cd "$SITE_DIR"
  if ! $CREATE_GH_PAGES_WORKFLOW; then
    warn "CREATE_GH_PAGES_WORKFLOW=false — skipping Pages workflow."
    return 0
  fi

  log "Creating GitHub Pages workflow..."
  mkdir -p .github/workflows
  cat > .github/workflows/hugo-pages.yml <<'EOF'
name: Deploy Hugo to GitHub Pages

on:
  push:
    branches: [ "main" ]
  workflow_dispatch:

permissions:
  contents: read
  pages: write
  id-token: write

concurrency:
  group: "pages"
  cancel-in-progress: true

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout
        uses: actions/checkout@v4
        with:
          submodules: true   # needed for theme submodule
          fetch-depth: 0
      - name: Setup Hugo
        uses: peaceiris/actions-hugo@v3
        with:
          hugo-version: 'latest'
          extended: true
      - name: Build
        run: hugo --minify
      - name: Upload artifact
        uses: actions/upload-pages-artifact@v3
        with:
          path: ./public

  deploy:
    needs: build
    runs-on: ubuntu-latest
    environment:
      name: github-pages
      url: ${{ steps.deployment.outputs.page_url }}
    steps:
      - name: Deploy to GitHub Pages
        id: deployment
        uses: actions/deploy-pages@v4
EOF
  git add .github/workflows/hugo-pages.yml
  git commit -m "ci: add GitHub Pages workflow" || true
  if [[ -n "$GITHUB_REPO" ]]; then
    git push || warn "Push failed; verify remote."
  fi
  log "Workflow created. In GitHub: Settings → Pages → Source: GitHub Actions."
}

print_next_steps() {
  cat <<EOF

Done! Next steps:

1) Open Obsidian and add the vault at: $VAULT_DIR
   - Put markdown posts in: $VAULT_DIR/$POSTS_SUBPATH
   - Put images in:         $VAULT_DIR/$IMAGES_SUBPATH (reference them as /$IMAGES_SUBPATH/your.png)

2) Sync notes/images into Hugo any time:
   $SITE_DIR/script.sh

3) Run a local dev server:
   hugo server -t $THEME_NAME -s $SITE_DIR
   → http://localhost:1313

4) GitHub (optional):
   - Repo URL: ${GITHUB_REPO:-<not set>}
   - Branch:   $DEFAULT_BRANCH
   - If you enabled the workflow, set Pages to "GitHub Actions" in repo Settings.

EOF
}

main() {
  install_prereqs
  install_hugo
  install_obsidian
  create_vault
  create_hugo_site
  init_git_and_theme
  write_hugo_config
  write_sync_script_and_initial_sync
  setup_github_remote_and_push
  create_gh_pages_workflow
  print_next_steps
}

main "$@"
