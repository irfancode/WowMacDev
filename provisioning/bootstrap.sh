#!/usr/bin/env bash
# shellcheck disable=SC2059,SC1090
#
# mac-bootstrap — One-shot Mac setup from a clean install (WowMacDev provisioning)
#
# For beginners:
#   1. Open Terminal (Command+Space, type "Terminal", Enter)
#   2. Clone a pinned release (replace vX.Y.Z with a published tag/commit),
#      then run the bootstrap from that checkout:
#
#        git clone --depth 1 --branch vX.Y.Z https://github.com/irfancode/WowMacDev.git
#        bash WowMacDev/provisioning/provision.sh bootstrap
#
#   Avoid `curl | bash` from main: main is mutable. Pin a tag or commit so the
#   code you audit is the code you execute.
#   3. Wait 30-60 minutes. That's it.
#
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; BOLD='\033[1m'; NC='\033[0m'
ok()  { printf "${GREEN}✓${NC} %s\n" "$1"; }
info(){ printf "${BLUE}→${NC} %s\n" "$1"; }
warn(){ printf "${YELLOW}▲${NC} %s\n" "$1"; }
fail(){ printf "${RED}✗${NC} %s\n" "$1"; }
header(){ printf "\n${BOLD}══ %s ══${NC}\n" "$1"; }

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

# Optional preview mode: print the plan without changing anything.
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run|-n) DRY_RUN=1 ;;
    --help|-h)
      echo "Usage: bash bootstrap.sh [--dry-run]"
      exit 0
      ;;
    *)
      printf "Unknown option: %s\n" "$arg" >&2
      exit 2
      ;;
  esac
done

echo ""
echo "  ╔══════════════════════════════════════════════╗"
echo "  ║     mac-bootstrap — macOS Setup Wizard       ║"
echo "  ║     Setting up your Mac... relax and wait    ║"
echo "  ╚══════════════════════════════════════════════╝"
echo ""
echo "  This will take 30–60 minutes (mostly downloads)."
echo "  You'll see a lot of text scrolling — that's normal."
echo "  If a popup asks for password, type your Mac login."
echo ""

if [ "$DRY_RUN" -eq 1 ]; then
  header "Dry run — no changes will be made"
  formula_count="$(grep -c '^brew "' "$REPO_DIR/Brewfile" || true)"
  cask_count="$(grep -c '^cask "' "$REPO_DIR/Brewfile" || true)"
  ext_count="$(grep -c '^vscode "' "$REPO_DIR/Brewfile" || true)"
  info "Would install Xcode Command Line Tools and Rosetta 2 if missing"
  info "Would run: brew bundle install --file=$REPO_DIR/Brewfile"
  info "           ($formula_count formulae, $cask_count casks, $ext_count VS Code extensions)"
  info "Would apply macOS preferences via install/macos.sh"
  info "Would install standalone dev tools via install/dev-tools.sh"
  info "Would back up then install dotfiles under \$HOME (manifest in ~/.local/state/wowmacdev)"
  info "Would install ~/.local/bin/update-tools"
  echo ""
  echo "  Dry run complete — nothing was installed or overwritten."
  exit 0
fi

# ── Phase 0: Prerequisites ────────────────────────────────────
header "Phase 0: Prerequisites"
info "Checking prerequisites..."

# Xcode Command Line Tools
if ! xcode-select -p &>/dev/null; then
  info "Installing Xcode Command Line Tools..."
  info "  If a popup appears, click 'Install' and wait for it to finish."
  xcode-select --install 2>/dev/null || warn "xcode-select --install reported an error; check manually"
  # Wait for the installer instead of blocking on `read` — the documented
  # one-liner path runs non-interactively.
  for _ in $(seq 1 120); do
    xcode-select -p &>/dev/null && break
    sleep 5
  done
  if xcode-select -p &>/dev/null; then
    ok "Xcode CLT installed"
  else
    warn "Xcode CLT not detected after 10 minutes; continuing"
  fi
else
  ok "Xcode CLT present"
fi

# Rosetta 2 (for any x86_64 binaries). On Intel this already succeeds.
if ! arch -x86_64 /usr/bin/true 2>/dev/null; then
  info "Installing Rosetta 2..."
  /usr/sbin/softwareupdate --install-rosetta --agree-to-license || \
    warn "Rosetta 2 install failed; x86_64 tools may not work"
else
  ok "Rosetta 2 present"
fi

# ── Phase 1: Homebrew & packages ──────────────────────────────
header "Phase 1: Homebrew & System Packages"
# Non-fatal here so later phases still run; remembered for the final summary.
BREW_STATUS=0
bash "$REPO_DIR/install/brew.sh" || BREW_STATUS=$?

# Ensure brew is in PATH (Apple Silicon or Intel)
if command -v brew >/dev/null 2>&1; then
  eval "$(brew shellenv)"
elif [ -x /opt/homebrew/bin/brew ]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x /usr/local/bin/brew ]; then
  eval "$(/usr/local/bin/brew shellenv)"
fi

# ── Phase 2: macOS Preferences ────────────────────────────────
header "Phase 2: macOS Preferences"
bash "$REPO_DIR/install/macos.sh"

# ── Phase 3: Dev Tools (Node, Go, Neovim, fzf, rg, bat, etc.) ─
header "Phase 3: Developer Tools"
bash "$REPO_DIR/install/dev-tools.sh"

# ── Phase 4: Shell & Configs ──────────────────────────────────
header "Phase 4: Shell Configuration"

# Backup-then-install helper (idempotent, preserves existing dotfiles).
# Broken symlinks count too; one timestamp + a manifest makes rollback easy.
BACKUP_TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_MANIFEST="$HOME/.local/state/wowmacdev/backups-$BACKUP_TS.txt"
mkdir -p "$(dirname "$BACKUP_MANIFEST")"
: > "$BACKUP_MANIFEST"

record_backup() {
  printf '%s -> %s\n' "$1" "$2" >> "$BACKUP_MANIFEST"
}

install_dotfile() {
  local src="$1" dest="$2" backup
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    backup="$dest.backup.$BACKUP_TS"
    if mv "$dest" "$backup" 2>/dev/null; then
      record_backup "$dest" "$backup"
      info "Backed up existing $dest"
    else
      warn "Could not back up $dest; leaving it untouched"
      return 1
    fi
  fi
  cp "$src" "$dest"
}

# ── Zsh shell profiles ─────────────────────────────────────
info "Installing .zshrc / .zprofile / .profile..."
mkdir -p "$HOME/.local/bin" "$HOME/.local/share/zsh/plugins"
install_dotfile "$REPO_DIR/config/zsh/.zshrc" "$HOME/.zshrc"
install_dotfile "$REPO_DIR/config/zsh/.zprofile" "$HOME/.zprofile"
install_dotfile "$REPO_DIR/config/zsh/.profile" "$HOME/.profile"

# ── Git global config ─────────────────────────────────────
info "Installing .gitconfig..."
install_dotfile "$REPO_DIR/config/git/.gitconfig" "$HOME/.gitconfig"

# ── Starship prompt ───────────────────────────────────────
info "Installing Starship config..."
mkdir -p "$HOME/.config"
cp "$REPO_DIR/config/starship/starship.toml" "$HOME/.config/starship.toml"

# ── Ghostty terminal ──────────────────────────────────────
info "Installing Ghostty config..."
mkdir -p "$HOME/.config/ghostty"
cp "$REPO_DIR/config/ghostty/config" "$HOME/.config/ghostty/config"

# ── Hyper terminal ─────────────────────────────────────────
info "Installing Hyper config..."
cp "$REPO_DIR/config/hyper/hyper.js" "$HOME/.hyper.js"

# ── fastfetch system info ─────────────────────────────────
info "Installing fastfetch config..."
mkdir -p "$HOME/.config/fastfetch"
cp "$REPO_DIR/config/fastfetch/config.jsonc" "$HOME/.config/fastfetch/config.jsonc"

# ── Zellij multiplexer ────────────────────────────────────
info "Installing Zellij config..."
mkdir -p "$HOME/.config/zellij"
cp "$REPO_DIR/config/zellij/config.kdl" "$HOME/.config/zellij/config.kdl"

# ── btop ──────────────────────────────────────────────────
info "Installing btop config..."
mkdir -p "$HOME/.config/btop"
cp "$REPO_DIR/config/btop/btop.conf" "$HOME/.config/btop/btop.conf"

# ── Neovim ────────────────────────────────────────────────
info "Installing Neovim config..."
if [ -e "$HOME/.config/nvim" ] || [ -L "$HOME/.config/nvim" ]; then
  nvim_backup="$HOME/.config/nvim.backup.$BACKUP_TS"
  if mv "$HOME/.config/nvim" "$nvim_backup" 2>/dev/null; then
    record_backup "$HOME/.config/nvim" "$nvim_backup"
    info "Backed up existing ~/.config/nvim"
  else
    warn "Could not back up ~/.config/nvim; skipping its config install"
  fi
fi
if [ ! -e "$HOME/.config/nvim" ] && [ ! -L "$HOME/.config/nvim" ]; then
  cp -R "$REPO_DIR/config/nvim" "$HOME/.config/nvim"
fi

# Zsh plugins: clone only when neither Homebrew nor a local copy provides them.
ZSH_PLUGIN_DIR="$HOME/.local/share/zsh/plugins"
mkdir -p "$ZSH_PLUGIN_DIR"
BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
ensure_zsh_plugin() {
  # Bash 3.2 expands all assignments before applying them; build `dest` on its
  # own line so `$name` is already defined.
  local name="$1"
  local rel="$2"
  local dest="$ZSH_PLUGIN_DIR/$name"
  [ -f "$dest/$rel" ] && return 0
  if [ -n "$BREW_PREFIX" ] && [ -f "$BREW_PREFIX/share/$rel" ]; then
    return 0
  fi
  info "Installing $name..."
  git clone --depth 1 "https://github.com/zsh-users/$name" "$dest"
}
ensure_zsh_plugin zsh-autosuggestions zsh-autosuggestions/zsh-autosuggestions.zsh
ensure_zsh_plugin zsh-syntax-highlighting zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# FZF key bindings & completion (handled by `fzf --zsh` in .zshrc;
# just ensure the binary is present). No ~/.fzf legacy install needed.
if command -v fzf &>/dev/null && fzf --zsh >/dev/null 2>&1; then
  info "fzf shell integration available"
else
  warn "fzf not present or legacy; ensure it's installed via Brewfile"
fi

# ── Phase 5: Post-setup ───────────────────────────────────────
header "Phase 5: Final Touches"

info "Creating local state directories..."
mkdir -p "$HOME/.local/state" "$HOME/.local/bin" "$HOME/go"

# Install update-tools script
cp "$REPO_DIR/scripts/update-tools.sh" "$HOME/.local/bin/update-tools"
chmod +x "$HOME/.local/bin/update-tools"

# Cargo binaries are installed by the Brewfile's `cargo "du-dust"` stanza.

# Source new shell config
info "Sourcing new shell config..."
source "$HOME/.zshrc" 2>/dev/null || true

echo ""
if [ "$BREW_STATUS" -eq 0 ]; then
  echo "  ╔══════════════════════════════════════════════╗"
  echo "  ║         ✅  ALL DONE!  Your Mac is set up.   ║"
  echo "  ╚══════════════════════════════════════════════╝"
else
  echo "  ╔══════════════════════════════════════════════╗"
  echo "  ║   ⚠️  SETUP FINISHED WITH BREWFILE ERRORS     ║"
  echo "  ╚══════════════════════════════════════════════╝"
  warn "Review ~/.local/state/wowmacdev/brew-bundle.log"
fi
echo ""
FORMULA_COUNT="$(brew list --formula -1 2>/dev/null | wc -l | tr -d ' ')"
CASK_COUNT="$(brew list --cask -1 2>/dev/null | wc -l | tr -d ' ')"
FONT_COUNT="$(brew list --cask -1 2>/dev/null | grep -c '^font-' || true)"
echo "  ${GREEN}What was installed:${NC}"
echo "    ${FORMULA_COUNT:-0} command-line tools (via Homebrew)"
echo "    ${CASK_COUNT:-0} applications (VS Code, Docker, browsers, etc.)"
echo "    ${FONT_COUNT:-0} programming fonts (JetBrains Mono, Fira Code, etc.)"
echo "    macOS settings (dark mode, fast keyboard, Finder tweaks)"
echo "    Shell config with colored prompt and smart search"
echo "    Ghostty terminal with Monokai Pro theme"
echo "    Neovim editor with LazyVim"
echo "    Dotfile backups: $BACKUP_MANIFEST"
echo ""
echo "  ${YELLOW}▶  NEXT STEPS (for beginners):${NC}"
echo ""
echo "    ${BOLD}1. Close this Terminal window and open a new one${NC}"
echo "       (Press Command+Space, type 'Terminal', Enter)"
echo "       You'll now see a colored prompt — that's normal!"
echo ""
echo "    ${BOLD}2. Find 'Ghostty' in your Applications folder${NC}"
echo "       (or press Command+Space, type 'Ghostty', Enter)"
echo "       This is your new terminal — it looks much better."
echo ""
echo "    ${BOLD}3. Connect to GitHub (optional):${NC}"
echo "       In Terminal, type:  gh auth login"
echo "       Then follow the on-screen instructions."
echo ""
echo "  ${YELLOW}▶  Need help?${NC}"
echo "    Open https://github.com/irfancode/WowMacDev"
echo "    Or run: cat ~/.zshrc"
echo ""

exit "$BREW_STATUS"
