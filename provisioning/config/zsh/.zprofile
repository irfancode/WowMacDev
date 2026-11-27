# ═══════════════════════════════════════════════════════════
# .zprofile — Zsh login shell environment (WowMacDev)
# Loaded once per login: PATH, brew, toolchain env vars.
# Interactive shell features live in .zshrc.
# ═══════════════════════════════════════════════════════════

# ── Homebrew ──────────────────────────────────────────────
if [ -x /opt/homebrew/bin/brew ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x /usr/local/bin/brew ]; then
    eval "$(/usr/local/bin/brew shellenv)"
fi

# ── Local bin dirs ────────────────────────────────────────
[ -d "$HOME/.local/bin" ] && export PATH="$HOME/.local/bin:$PATH"
[ -d "$HOME/bin" ]        && export PATH="$HOME/bin:$PATH"
[ -d "$HOME/go/bin" ]     && export PATH="$HOME/go/bin:$PATH"
[ -d "$HOME/.cargo/bin" ] && export PATH="$HOME/.cargo/bin:$PATH"
[ -d "$HOME/.krew/bin" ]  && export PATH="$HOME/.krew/bin:$PATH"

# ── Homebrew keg-only formulas ────────────────────────────
if command -v brew >/dev/null 2>&1; then
    _brew_prefix="$(brew --prefix 2>/dev/null || true)"
    [ -n "$_brew_prefix" ] || _brew_prefix="/opt/homebrew"
    for keg in mysql-client sqlite openjdk rustup; do
        [ -d "$_brew_prefix/opt/$keg/bin" ] && export PATH="$_brew_prefix/opt/$keg/bin:$PATH"
    done
    # openjdk@21 is installed but intentionally not linked (openjdk 27 is
    # the default). Opt in per-command with JAVA_HOME="$JAVA_HOME_21".
    [ -d "$_brew_prefix/opt/openjdk@21" ] && export JAVA_HOME_21="$_brew_prefix/opt/openjdk@21"
fi

# ── Editor / pager defaults ───────────────────────────────
export EDITOR='nvim'
export VISUAL='nvim'

# ── XDG Base Directory ────────────────────────────────────
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_STATE_HOME="$HOME/.local/state"

# ── Locale ────────────────────────────────────────────────
export LANG="${LANG:-en_US.UTF-8}"
export LC_ALL="${LC_ALL:-en_US.UTF-8}"

# ── Java (SDKMAN) ─────────────────────────────────────────
export SDKMAN_DIR="$HOME/.sdkman"
[ -s "$SDKMAN_DIR/bin/sdkman-init.sh" ] && source "$SDKMAN_DIR/bin/sdkman-init.sh"

# ── Rust (rustup) ─────────────────────────────────────────
[ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env"
