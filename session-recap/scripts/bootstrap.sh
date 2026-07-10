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

# Install helper scripts ONLY if absent. Never overwrite an existing file: on the
# source machine ~/.claude/scripts is the authoritative copy and may be under active
# edit in another session, so a mtime-based "refresh" would clobber live work. A
# fresh machine has no file → gets seeded; an existing install is left untouched.
# (To push an updated script to a machine that already has it, remove the old file
# or re-run with FORCE_INSTALL=1.)
for f in pii_scrub.py weekly-memory-digest.sh send_digest_email.py setup-weekly-digest.sh session-end-recap.sh; do
  src="$PLUGIN_ROOT/scripts/$f"
  dst="$DEST/$f"
  [ -f "$src" ] || continue
  if [ ! -f "$dst" ] || [ -n "${FORCE_INSTALL:-}" ]; then
    cp "$src" "$dst" && chmod +x "$dst" 2>/dev/null || true
  fi
done

# Seed the data-home docs on first run only (never clobber accumulated data).
[ -f "$RECAPS/README.md" ]       || cp "$PLUGIN_ROOT/recaps/README.md" "$RECAPS/README.md" 2>/dev/null || true
[ -f "$RECAPS/anti-patterns.md" ] || cp "$PLUGIN_ROOT/recaps/anti-patterns.template.md" "$RECAPS/anti-patterns.md" 2>/dev/null || true

# Fire the weekly digest — self-gates (skips unless ~a week has elapsed) and
# self-locks, so this is safe to launch on every session start. Detached so it
# never delays the session. Skipped entirely if the user opts out.
if [ -z "${SESSION_RECAP_NO_DIGEST:-}" ] && [ -x "$DEST/weekly-memory-digest.sh" ]; then
  nohup "$DEST/weekly-memory-digest.sh" >/dev/null 2>&1 &
fi

exit 0
