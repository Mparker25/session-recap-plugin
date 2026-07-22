#!/usr/bin/env bash
# Automatic close-session recap — runs from a SessionEnd hook.
#
# Reads the hook's JSON from stdin ({session_id, transcript_path, cwd, reason}),
# gates out sessions not worth recapping, then launches a DETACHED headless
# `claude -p` that runs the session-recap agent over the ended session's
# transcript. Detached because a recap takes minutes and SessionEnd must not
# delay the CLI's exit.
#
# Gates (all must pass):
#   - not a nested/derived Claude session (weekly digest, another recap)
#   - transcript exists and is substantial (>= RECAP_MIN_USER_MSGS user
#     messages, default 3, and >= RECAP_MIN_BYTES, default 20000)
#   - this session_id has not already been recapped (marker dir)
#
# Headless caveat: the recap agent normally proposes CLAUDE.md / hook / repo-doc
# changes for interactive approval. With nobody to approve, the child is told to
# write those proposals to ~/.claude/recaps/pending/ instead of applying them.
#
# Config (optional, ~/.claude/weekly-digest.conf or env):
#   RECAP_MIN_USER_MSGS, RECAP_MIN_BYTES, SESSION_RECAP_NO_AUTORECAP=1 (opt out)
set -uo pipefail

# Re-entry guard: the headless child below is itself a Claude session whose own
# SessionEnd would re-fire this hook. CLAUDE_WEEKLY_DIGEST covers the digest's
# claude -p child the same way.
if [ -n "${CLAUDE_AUTORECAP:-}" ] || [ -n "${CLAUDE_WEEKLY_DIGEST:-}" ]; then exit 0; fi

CONF="$HOME/.claude/weekly-digest.conf"
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF" || true
[ -n "${SESSION_RECAP_NO_AUTORECAP:-}" ] && exit 0

MIN_MSGS="${RECAP_MIN_USER_MSGS:-3}"
MIN_BYTES="${RECAP_MIN_BYTES:-20000}"
LOG="$HOME/.claude/recaps/session-end.log"
MARKERS="$HOME/.claude/recaps/.recapped"
PENDING="$HOME/.claude/recaps/pending"
mkdir -p "$(dirname "$LOG")" "$MARKERS" "$PENDING" "$HOME/.claude/recaps/sessions"
log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }

IN="$(cat)"
get() { printf '%s' "$IN" | /usr/bin/python3 -c "import json,sys; print(json.load(sys.stdin).get('$1') or '')" 2>/dev/null; }
SESSION_ID="$(get session_id)"
TRANSCRIPT="$(get transcript_path)"
CWD="$(get cwd)"
REASON="$(get reason)"

[ -n "$SESSION_ID" ] && [ -f "$TRANSCRIPT" ] || exit 0

# One recap per session, ever — atomic via mkdir. Also makes it harmless if the
# hook is registered twice (e.g. user settings + plugin hooks both active).
if ! mkdir "$MARKERS/$SESSION_ID" 2>/dev/null; then exit 0; fi

# Substance gates: skip greetings, one-liners, and utility sessions.
BYTES=$(wc -c < "$TRANSCRIPT" | tr -d ' ')
USER_MSGS=$(grep -cE '"type": ?"user"' "$TRANSCRIPT" 2>/dev/null)   # prints 0 even on exit 1
USER_MSGS=${USER_MSGS:-0}
if [ "$BYTES" -lt "$MIN_BYTES" ] || [ "$USER_MSGS" -lt "$MIN_MSGS" ]; then
  log "skip $SESSION_ID (reason=$REASON): too small ($BYTES bytes, $USER_MSGS user msgs)"
  rmdir "$MARKERS/$SESSION_ID" 2>/dev/null || true   # tiny now, maybe resumed later
  exit 0
fi

# Resolve the claude binary (hooks may run with a minimal PATH).
CLAUDE_BIN="$(command -v claude 2>/dev/null || true)"
if [ -z "$CLAUDE_BIN" ]; then
  for p in "$HOME/.claude/local/claude" "/opt/homebrew/bin/claude" \
           "/usr/local/bin/claude" "$HOME/.local/bin/claude"; do
    [ -x "$p" ] && CLAUDE_BIN="$p" && break
  done
fi
[ -z "$CLAUDE_BIN" ] && { log "ERROR: claude binary not found"; exit 0; }

PROJECT_ROOT="${CWD:-$HOME}"
# Collapse "/." into "--" BEFORE collapsing plain "/" into "-": Claude Code's own
# project-slug convention does this, so a cwd containing a dot-directory segment
# (e.g. a git worktree at .claude/worktrees/<name>) needs the same order or this
# resolves to the wrong project's memory directory instead of failing loudly.
SLUG="$(printf '%s' "$PROJECT_ROOT" | sed 's#/\.#--#g; s#/#-#g')"
TODAY="$(date +%F)"

PROMPT="Run the session-recap agent (Task tool, subagent_type \"session-recap:session-recap\"; if
that agent type is unavailable, follow ~/.claude/plugins/cache/*/session-recap/*/agents/session-recap.md
yourself) over a session that just ended. Pass it:
- transcript_path: $TRANSCRIPT
- project_slug: $SLUG
- project_root: $PROJECT_ROOT
- today: $TODAY
This is a HEADLESS run — nobody can approve proposals interactively. The agent may write
per-project memory, metrics, and anti-patterns as usual, but any proposed CLAUDE.md, hook,
settings, or repo-doc change must NOT be applied; write each proposal verbatim to
$PENDING/$SESSION_ID.md instead, for review in a future session."

log "recap $SESSION_ID (reason=$REASON, $BYTES bytes, $USER_MSGS user msgs) cwd=$PROJECT_ROOT"
(
  cd "$PROJECT_ROOT" 2>/dev/null || cd "$HOME"
  CLAUDE_AUTORECAP=1 nohup "$CLAUDE_BIN" -p "$PROMPT" \
    --model sonnet \
    --allowedTools "Task" "Read" "Write" "Edit" "Grep" "Glob" "Bash" \
    < /dev/null >> "$LOG" 2>&1 &
)
exit 0
