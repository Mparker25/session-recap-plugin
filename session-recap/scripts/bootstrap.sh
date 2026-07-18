#!/usr/bin/env bash
# session-recap bootstrap — runs from the plugin's SessionStart hook.
#
# The recap *agent* refers to its helper scripts at the stable, machine-agnostic
# path `~/.claude/scripts/...` (it has no reliable ${CLAUDE_PLUGIN_ROOT} of its
# own). So on each session start we idempotently install/refresh those scripts
# from the plugin into ~/.claude/scripts, seed the ~/.claude/recaps data home,
# and kick the gated weekly digest in the background. Everything here is a no-op
# on the second run, and nothing here ever deletes.
set -euo pipefail

PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
DEST="$HOME/.claude/scripts"
RECAPS="$HOME/.claude/recaps"

mkdir -p "$DEST" "$RECAPS/sessions"

# A script's revision is its `# SCRIPT_REV: <yyyymmddNN>` stamp; unstamped -> 0.
script_rev() { sed -n 's/^# SCRIPT_REV: \([0-9][0-9]*\).*/\1/p' "$1" 2>/dev/null | head -1; }

# Install when absent; refresh when the plugin ships a strictly NEWER rev stamp.
# A locally-edited copy is never clobbered unless the plugin's stamp exceeds its
# stamp — to protect local edits from a future plugin release, bump the local
# `# SCRIPT_REV:` line (and ideally upstream the change). FORCE_INSTALL=1 still
# overwrites unconditionally.
for f in pii_scrub.py weekly-memory-digest.sh send_digest_email.py setup-weekly-digest.sh session-end-recap.sh; do
  src="$PLUGIN_ROOT/scripts/$f"
  dst="$DEST/$f"
  [ -f "$src" ] || continue
  if [ ! -f "$dst" ] || [ -n "${FORCE_INSTALL:-}" ]; then
    cp "$src" "$dst" && chmod +x "$dst" 2>/dev/null || true
    continue
  fi
  srev="$(script_rev "$src")"; drev="$(script_rev "$dst")"
  if [ -n "$srev" ] && [ "${srev:-0}" -gt "${drev:-0}" ] 2>/dev/null; then
    cp "$src" "$dst" && chmod +x "$dst" 2>/dev/null || true
  fi
done

# Seed the data-home docs on first run only (never clobber accumulated data).
[ -f "$RECAPS/README.md" ]       || cp "$PLUGIN_ROOT/recaps/README.md" "$RECAPS/README.md" 2>/dev/null || true
[ -f "$RECAPS/anti-patterns.md" ] || cp "$PLUGIN_ROOT/recaps/anti-patterns.template.md" "$RECAPS/anti-patterns.md" 2>/dev/null || true

# Load the user conf so opt-outs set there (not just in the env) take effect.
CONF="$HOME/.claude/weekly-digest.conf"
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF" || true

# Fire the weekly digest — self-gates (designated launcher host, one note per
# ISO week, ~a week elapsed) and self-locks, so this is safe to launch on every
# session start. Detached so it never delays the session. Skipped entirely if
# the user opts out.
if [ -z "${SESSION_RECAP_NO_DIGEST:-}" ] && [ -x "$DEST/weekly-memory-digest.sh" ]; then
  nohup "$DEST/weekly-memory-digest.sh" >/dev/null 2>&1 &
fi

exit 0
