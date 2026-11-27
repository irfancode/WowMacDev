#!/usr/bin/env bash
set -euo pipefail

BREW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BREWFILE="$BREW_DIR/Brewfile"
LOG_DIR="$HOME/.local/state/wowmacdev"
LOG_FILE="$LOG_DIR/brew-bundle.log"

# Retry transient CDN/HTTP2 hiccups (e.g. Microsoft's updater package)
# instead of failing on the first request.
export HOMEBREW_CURL_RETRIES="${HOMEBREW_CURL_RETRIES:-3}"

echo "==> Installing Homebrew..."
if ! command -v brew &>/dev/null; then
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  if [ "$(uname -m)" = "arm64" ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  else
    eval "$(/usr/local/bin/brew shellenv)"
  fi
else
  echo "    Homebrew already installed"
fi

mkdir -p "$LOG_DIR"

# rustup is keg-only; make cargo visible before `brew bundle` evaluates the
# `cargo "du-dust"` stanza, and keep ~/.cargo/bin (rustup's toolchain) on PATH.
RUSTUP_PREFIX="$(brew --prefix rustup 2>/dev/null || true)"
[ -n "$RUSTUP_PREFIX" ] && [ -d "$RUSTUP_PREFIX/bin" ] && export PATH="$RUSTUP_PREFIX/bin:$PATH"
export PATH="$HOME/.cargo/bin:$PATH"

# One pass only: log everything, then retry just the entries that failed.
# The previous quiet-then-verbose approach re-ran the entire bundle, which
# doubled download time and produced two sudo prompts.
echo "==> Installing formulae and casks..."
echo "    (full log: $LOG_FILE)"

status=0
brew bundle install --file="$BREWFILE" --verbose 2>&1 | tee "$LOG_FILE" || status=$?

if [ "$status" -ne 0 ]; then
  echo "→ Some Brewfile entries failed; retrying only those entries."

  failed_names() {
    {
      sed -nE 's/^[[:space:]]*Installing (.+) has failed![[:space:]]*$/\1/p' "$LOG_FILE"
      sed -nE "s/.*Download failed on Cask '([^']+)'.*/\1/p" "$LOG_FILE"
      sed -nE 's/^[[:space:]]*Error: ([^ ]+) has been disabled.*/\1/p' "$LOG_FILE"
      sed -nE 's/^[[:space:]]*Error: No available formula with the name "([^"]+)".*/\1/p' "$LOG_FILE"
      sed -nE 's/^[[:space:]]*Failed Installing Extensions: (.*)$/\1/p' "$LOG_FILE" \
        | tr ',' '\n'
    } | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' \
      | grep -v '^$' | sort -u
  }

  brewfile_stanza() {
    local name="$1" stanza
    for stanza in brew cask mas vscode cargo tap; do
      if grep -qF "${stanza} \"${name}\"" "$BREWFILE"; then
        echo "$stanza"
        return 0
      fi
    done
    echo "unknown"
  }

  retry_entry() {
    local name="$1" stanza id
    stanza="$(brewfile_stanza "$name")"
    case "$stanza" in
      brew)
        brew install "$name" || return 1
        ;;
      cask)
        brew install --cask "$name" || return 1
        ;;
      cargo)
        { command -v cargo >/dev/null && cargo install "$name"; } || return 1
        ;;
      vscode)
        { command -v code >/dev/null && code --install-extension "$name"; } || return 1
        ;;
      mas)
        id="$(sed -nE "s/^[[:space:]]*mas \"${name}\", id: ([0-9]+).*/\1/p" "$BREWFILE" | head -1)"
        { [ -n "$id" ] && mas install "$id"; } || return 1
        ;;
      tap)
        brew tap "$name" || return 1
        ;;
      *)
        # Dependencies can fail even though they are not direct Brewfile
        # entries; try formula first, then cask, before giving up.
        echo "    WARNING: '$name' is not a direct Brewfile entry; trying formula/cask"
        { brew install "$name" || brew install --cask "$name"; } || return 1
        ;;
    esac
  }

  failed="$(failed_names)"
  if [ -z "$failed" ]; then
    echo "→ WARNING: brew bundle failed but no failed entries could be identified."
    echo "  Review $LOG_FILE"
    exit 1
  fi

  remaining=()
  while IFS= read -r name; do
    [ -z "$name" ] && continue
    echo "    Retrying: $name ($(brewfile_stanza "$name"))"
    if ! retry_entry "$name"; then
      remaining+=("$name")
    fi
  done <<< "$failed"

  if [ "${#remaining[@]}" -gt 0 ]; then
    echo "→ WARNING: still failed after retry: ${remaining[*]}"
    echo "  Review $LOG_FILE"
    exit 1
  fi
fi

# Mac App Store apps are declared in the Brewfile (`mas` stanza), so brew
# bundle already installed them above. `install/mas-list.txt` stays as an
# export artifact for mac-app-sync, not a second install path.

# npm global packages: none installed here — corepack (Node's official manager)
# provides pnpm/yarn via npm, so there are no brew pnpm/yarn formulae to link.
# This avoids the previous collision where brew and corepack both claimed
# /opt/homebrew/bin/pnpm and /opt/homebrew/bin/yarn. See Brewfile notes.

echo "==> Brew install complete"
