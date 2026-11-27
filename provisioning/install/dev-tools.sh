#!/usr/bin/env bash
# shellcheck disable=SC1090
set -euo pipefail

TOOLS_DIR="$HOME/.local/bin"
OPT_DIR="$HOME/.local/opt"
case "$(uname -m)" in
  arm64)  NVIM_ARCH="arm64";   GO_PLATFORM="darwin-arm64" ;;
  x86_64) NVIM_ARCH="x86_64";  GO_PLATFORM="darwin-amd64" ;;
  *) echo "Unsupported CPU architecture: $(uname -m)" >&2; exit 1 ;;
esac
mkdir -p "$TOOLS_DIR" "$OPT_DIR"

echo "==> Installing standalone CLI tools..."

install_gh_release() {
  local repo="$1" patterns="$2" binary="$3"
  local tag ver f
  # Brewfile installs most of these already; never overwrite a working binary
  # with a second copy from GitHub (wasted download + version skew).
  command -v "$binary" >/dev/null 2>&1 && return 0
  if ! command -v gh >/dev/null 2>&1; then
    echo "    WARNING: gh not available; cannot install $binary fallback"
    return 0
  fi
  tag=$(gh release view -R "$repo" --json tagName --jq .tagName 2>/dev/null) || {
    echo "    WARNING: could not resolve latest $binary release; skipping"
    return 0
  }
  ver=$(echo "$tag" | sed 's/^v//')
  echo "    Installing $binary v$ver ..."
  local work p
  local -a parts=()
  local -a pattern_args=()
  IFS=' ' read -r -a parts <<< "$patterns"
  for p in "${parts[@]}"; do pattern_args+=(-p "$p"); done
  work=$(mktemp -d)
  # Download into a work dir keeping the ORIGINAL asset filename so we can
  # detect tar.gz vs zip from the actual file, not from gh's output text.
  gh release download "$tag" -R "$repo" "${pattern_args[@]}" --clobber --dir "$work" 2>/dev/null || {
    rm -rf "$work"
    echo "    WARNING: could not download $binary ($patterns); skipping"
    return 0
  }
  # Capture the actual downloaded asset name; gh keeps the original filename.
  f=$(find "$work" -maxdepth 1 -type f -print -quit)
  if [ -z "$f" ]; then
    rm -rf "$work"
    echo "    WARNING: no archive found for $binary; skipping"
    return 0
  fi
  case "$f" in
    *.tar.gz|*.tgz)
      tar xzf "$f" -C "$work"
      ;;
    *.zip)
      unzip -qo "$f" -d "$work"
      ;;
    *)
      rm -rf "$work"
      echo "    WARNING: unknown archive type for $binary ($f); skipping"
      return 0
      ;;
  esac
  # Locate the binary anywhere in the extracted tree.
  if [ -f "$work/$binary" ]; then
    cp "$work/$binary" "$TOOLS_DIR/$binary"
  else
    find "$work" -name "$binary" -type f -exec cp {} "$TOOLS_DIR/$binary" \; 2>/dev/null || true
  fi
  chmod +x "$TOOLS_DIR/$binary"
  rm -rf "$work"
}

# Neovim
if ! command -v nvim &>/dev/null; then
  echo "    Installing Neovim..."
  latest=$(gh release view neovim/neovim --json tagName --jq .tagName | sed 's/^v//')
  gh release download "v$latest" -R neovim/neovim -p "nvim-macos-${NVIM_ARCH}.tar.gz" --clobber -O /tmp/nvim.tar.gz
  tar xzf /tmp/nvim.tar.gz -C "$OPT_DIR"
  ln -sf "$OPT_DIR/nvim-macos-${NVIM_ARCH}/bin/nvim" "$TOOLS_DIR/nvim"
  rm /tmp/nvim.tar.gz
fi

# Node.js comes from the Brewfile. A standalone tarball install used to live
# here pinned to Node 22 while brew installed Node 26, producing two competing
# versions on PATH. Keep the Brewfile as the single source of truth.

# Go
if ! command -v go &>/dev/null; then
  echo "    Installing Go..."
  # golang/go has no "latest" GitHub release (404), so resolve the newest
  # STABLE tag (excludes rc/beta/nightly) from the remote tag list.
  latest=$(git ls-remote --tags --refs https://github.com/golang/go 'go1.*' \
    2>/dev/null | awk -F/ '{print $3}' | grep -E '^go[0-9]+\.[0-9]+\.[0-9]+$' \
    | sort -V | tail -1 | sed 's/^go//')
  if [ -z "$latest" ]; then
    echo "    WARNING: could not determine latest Go version; skipping"
  else
    echo "    Installing Go v${latest} (${GO_PLATFORM})..."
    curl -fsSL "https://go.dev/dl/go${latest}.${GO_PLATFORM}.tar.gz" -o /tmp/go.tar.gz
    tar xzf /tmp/go.tar.gz -C "$OPT_DIR"
    mv "$OPT_DIR/go" "$OPT_DIR/go${latest}" 2>/dev/null || true
    ln -sf "$OPT_DIR/go${latest}/bin/go" "$TOOLS_DIR/go"
    ln -sf "$OPT_DIR/go${latest}/bin/gofmt" "$TOOLS_DIR/gofmt"
    rm /tmp/go.tar.gz
  fi
fi

# Each fallback accepts both Apple Silicon and Intel asset names.
# fzf
install_gh_release "junegunn/fzf" "fzf-*-darwin_arm64.tar.gz fzf-*-darwin_amd64.tar.gz" "fzf"

# ripgrep
install_gh_release "BurntSushi/ripgrep" "ripgrep-*-aarch64-apple-darwin.tar.gz ripgrep-*-x86_64-apple-darwin.tar.gz" "rg"

# bat
install_gh_release "sharkdp/bat" "bat-*-aarch64-apple-darwin.tar.gz bat-*-x86_64-apple-darwin.tar.gz" "bat"

# lsd
install_gh_release "lsd-rs/lsd" "lsd-*-aarch64-apple-darwin.tar.gz lsd-*-x86_64-apple-darwin.tar.gz" "lsd"

# lazygit (asset casing changed between releases; match either)
install_gh_release "jesseduffield/lazygit" "lazygit_*_Darwin_*.tar.gz" "lazygit"

# zoxide
install_gh_release "ajeetdsouza/zoxide" "zoxide-*-aarch64-apple-darwin.tar.gz zoxide-*-x86_64-apple-darwin.tar.gz" "zoxide"

# starship
install_gh_release "starship/starship" "starship-aarch64-apple-darwin.tar.gz starship-x86_64-apple-darwin.tar.gz" "starship"

# GitHub CLI (gh) - usually via brew, but fallback
if ! command -v gh &>/dev/null; then
  install_gh_release "cli/cli" "gh_*_macOS_arm64.tar.gz gh_*_macOS_amd64.tar.gz" "gh"
fi

# Rust (via rustup)
if ! command -v rustc &>/dev/null; then
  echo "    Installing Rust via rustup..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
  source "$HOME/.cargo/env"
fi

echo "==> Dev tools installed"

# Ensure PATH
export PATH="$TOOLS_DIR:$PATH"
hash -r
