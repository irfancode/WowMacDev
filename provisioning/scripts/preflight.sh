#!/usr/bin/env bash
# preflight.sh — validate scripts + Brewfile before a bootstrap or release.
# Run directly, or via: ./provision.sh check
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BREWFILE="$REPO_DIR/Brewfile"
STATUS=0

warn() { printf '▲ %s\n' "$1"; }
ok()   { printf '✓ %s\n' "$1"; }

echo "==> Preflight: shell syntax"
syntax_failed=0
while IFS= read -r -d '' f; do
  bash -n "$f" || syntax_failed=1
done < <(find "$REPO_DIR" -name '*.sh' -type f -print0)
if [ "$syntax_failed" -eq 0 ]; then
  ok "bash syntax OK"
else
  warn "bash syntax errors found"
  STATUS=1
fi

echo "==> Preflight: shellcheck"
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck -x \
    "$REPO_DIR/provision.sh" \
    "$REPO_DIR/bootstrap.sh" \
    "$REPO_DIR/install/brew.sh" \
    "$REPO_DIR/install/dev-tools.sh" \
    "$REPO_DIR/install/macos.sh" \
    "$REPO_DIR/scripts/preflight.sh"; then
    ok "shellcheck OK"
  else
    warn "shellcheck findings"
    STATUS=1
  fi
else
  warn "shellcheck not installed; skipping"
fi

if command -v brew >/dev/null 2>&1; then
  echo "==> Preflight: Brewfile syntax"
  if brew bundle exec --file="$BREWFILE" true >/dev/null 2>&1; then
    ok "Brewfile parses"
  else
    warn "Brewfile failed to parse"
    STATUS=1
  fi

  echo "==> Preflight: disabled formulae"
  if command -v jq >/dev/null 2>&1; then
    today="$(date +%F)"
    while IFS= read -r name; do
      [ -z "$name" ] && continue
      disabled="$(brew info --json=v2 "$name" 2>/dev/null | jq -r '.formulae[0].disable_date // empty' || true)"
      # ISO dates sort lexicographically; only a date already reached is fatal.
      # Bash 3.2 (macOS default) has no `<=` operator inside `[[ ]]`.
      if [ -n "$disabled" ] && [ "$disabled" != "false" ] && \
         { [[ "$disabled" < "$today" ]] || [ "$disabled" = "$today" ]; }; then
        warn "$name is disabled since $disabled"
        STATUS=1
      fi
    done < <(grep -E '^brew "' "$BREWFILE" | sed -E 's/^brew "([^"]+)".*/\1/')
    ok "disabled-formula check complete"
  else
    warn "jq not installed; skipping disabled-formula check"
  fi

  echo "==> Preflight: bundle satisfaction"
  if brew bundle check --file="$BREWFILE" >/dev/null 2>&1; then
    ok "all Brewfile dependencies satisfied"
  else
    warn "Brewfile dependencies are not all installed (expected on a fresh Mac)"
  fi

  # `brew audit --strict` audits formulae/casks, not the Brewfile itself. Run
  # it against exactly the entries this Brewfile declares when explicitly
  # requested; findings are advisory because third-party taps have their own
  # style rules.
  echo "==> Preflight: Homebrew audit (opt-in)"
  if [ "${PREFLIGHT_AUDIT:-0}" = "1" ]; then
    formulae=()
    casks=()
    while IFS= read -r name; do
      [ -z "$name" ] || formulae+=("$name")
    done < <(grep -E '^brew "' "$BREWFILE" | sed -E 's/^brew "([^"]+)".*/\1/')
    while IFS= read -r name; do
      [ -z "$name" ] || casks+=("$name")
    done < <(grep -E '^cask "' "$BREWFILE" | sed -E 's/^cask "([^"]+)".*/\1/')
    audit_status=0
    [ "${#formulae[@]}" -eq 0 ] || brew audit --strict --formula "${formulae[@]}" || audit_status=1
    [ "${#casks[@]}" -eq 0 ]     || brew audit --strict --cask "${casks[@]}" || audit_status=1
    if [ "$audit_status" -eq 0 ]; then
      ok "brew audit --strict OK"
    else
      warn "brew audit --strict reported findings (advisory)"
    fi
  else
    warn "skipped; set PREFLIGHT_AUDIT=1 to audit Brewfile entries"
  fi
else
  warn "brew not installed; skipping Brewfile checks"
fi

if [ "$STATUS" -eq 0 ]; then
  echo "✅ Preflight passed"
else
  echo "▲ Preflight found issues"
fi
exit "$STATUS"
