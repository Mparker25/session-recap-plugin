#!/usr/bin/env bash
# SCRIPT_REV: 2026071801
# Weekly memory / recap digest.
#
# Standalone + portable: trigger it however each machine prefers — a Claude
# SessionStart / SubagentStop[session-recap] hook, a launchd/cron job, or by hand.
# Run manually any time with:  FORCE=1 ~/.claude/scripts/weekly-memory-digest.sh
# Vault location is overridable:  SECOND_BRAIN_VAULT=/path ~/.claude/scripts/weekly-memory-digest.sh
#
# Single-launcher: when the synced vault contains Config/digest-launcher-host.txt
# (or DIGEST_LAUNCHER_HOST is set in conf/env), only that host auto-generates the
# digest. Other machines skip silently — they still sync the resulting note.
# FORCE=1 bypasses this (manual intent wins).
#
# Pipeline: collect sources since the last review from Obsidian Sessions + ~/.claude
#   -> pre-scrub sources -> Claude summarizes WITH redaction -> final scrub
#   -> write a scrubbed weekly-review note into the (synced) Obsidian vault -> email it.
set -euo pipefail

# Re-entry guard: the headless `claude -p` below is itself a Claude session whose
# own SessionStart hook would re-invoke this script. The env var (inherited by that
# child) makes the nested call a no-op. The lock below is a second backstop.
if [ -n "${CLAUDE_WEEKLY_DIGEST:-}" ]; then exit 0; fi

# Load user config written by setup-weekly-digest.sh (digest folder, email from/to,
# Keychain service). Defaults below apply if it's absent.
CONF="$HOME/.claude/weekly-digest.conf"
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF" || true
# Export the email config so the emailer subprocess inherits it.
export DIGEST_EMAIL_FROM="${DIGEST_EMAIL_FROM:-}" \
       DIGEST_EMAIL_TO="${DIGEST_EMAIL_TO:-}" \
       DIGEST_KEYCHAIN_SERVICE="${DIGEST_KEYCHAIN_SERVICE:-}"

VAULT="${SECOND_BRAIN_VAULT:-$HOME/Documents/Second Brain}"
WEEKLY_DIR="$VAULT/Weekly Reviews"
SESSIONS_DIR="$VAULT/Sessions"
SCRUB="$HOME/.claude/scripts/pii_scrub.py"
EMAILER="$HOME/.claude/scripts/send_digest_email.py"
LOG="$HOME/.claude/recaps/weekly-digest.log"
LOCK="$HOME/.claude/recaps/.weekly-digest.lock"
ALERT_FILE="$HOME/.claude/recaps/.digest-alert"

mkdir -p "$(dirname "$LOG")"
log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }

# Scream on failure: macOS notification (with sound) + a breadcrumb file + log.
# $1 = warn|crit, rest = message.
alert() {
  local sev="$1"; shift; local msg="$*"
  log "ALERT[$sev]: $msg"
  printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$sev" "$msg" >> "$ALERT_FILE"
  local sound="Basso"; [ "$sev" = crit ] && sound="Sosumi"
  osascript -e "display notification \"$msg\" with title \"⚠️ Second Brain digest\" sound name \"$sound\"" >/dev/null 2>&1 || true
  if command -v terminal-notifier >/dev/null 2>&1; then
    terminal-notifier -title "Second Brain digest" -message "$msg" >/dev/null 2>&1 || true
  fi
}

# The vault must be readable from this context. launchd/SSH contexts are often
# TCC-blocked from ~/Documents; without this check they'd die mid-script with a
# cryptic non-zero exit and no trace. Skip loudly (in the log) instead.
if ! ls "$VAULT" >/dev/null 2>&1; then
  log "skip: vault not readable ($VAULT) — TCC-restricted context (launchd/SSH)?"
  exit 0
fi

# Single-launcher gate: only the designated host auto-generates. The marker file
# lives IN the synced vault so every machine sees the same designation without
# per-machine config. FORCE (manual run) bypasses.
LAUNCHER="${DIGEST_LAUNCHER_HOST:-}"
LAUNCHER_FILE="$VAULT/Config/digest-launcher-host.txt"
if [ -z "$LAUNCHER" ] && [ -f "$LAUNCHER_FILE" ]; then
  LAUNCHER="$(head -1 "$LAUNCHER_FILE" | tr -d '[:space:]')"
fi
if [ -z "${FORCE:-}" ] && [ -n "$LAUNCHER" ] && [ "$(hostname -s)" != "$LAUNCHER" ]; then
  log "skip: digest launcher is '$LAUNCHER'; this host is '$(hostname -s)'"
  exit 0
fi

WEEK="$(date +%G-W%V)"
TODAY="$(date +%F)"
OUT_FILE="$WEEKLY_DIR/$WEEK-review.md"

if [ -z "${FORCE:-}" ]; then
  # Primary gate, deterministic: this ISO week's note already exists (written by
  # any machine — it syncs). Never regenerate or overwrite it automatically.
  if [ -e "$OUT_FILE" ]; then exit 0; fi
  # Secondary freshness gate: a review written <6 days ago (e.g. late last week)
  # means the new week's note isn't due yet.
  if find "$WEEKLY_DIR" -name '*.md' -mtime -6 -print -quit 2>/dev/null | grep -q .; then
    exit 0
  fi
fi

# Atomic lock against concurrent / nested runs.
if ! mkdir "$LOCK" 2>/dev/null; then exit 0; fi

SRC="" ; SRC_FULL="" ; SRC_SCRUBBED="" ; OUT_RAW="" ; OUT_PRE="" ; OUT_SCRUB=""
cleanup() {
  rm -f "$SRC" "$SRC_FULL" "$SRC_SCRUBBED" "$OUT_RAW" "$OUT_PRE" "$OUT_SCRUB" 2>/dev/null || true
  rmdir "$LOCK" 2>/dev/null || true
}
trap cleanup EXIT

# Resolve the claude binary (hooks may run with a minimal PATH).
CLAUDE_BIN="$(command -v claude 2>/dev/null || true)"
if [ -z "$CLAUDE_BIN" ]; then
  for p in "$HOME/.claude/local/claude" "/opt/homebrew/bin/claude" \
           "/usr/local/bin/claude" "$HOME/.local/bin/claude"; do
    [ -x "$p" ] && CLAUDE_BIN="$p" && break
  done
fi
[ -z "$CLAUDE_BIN" ] && { log "ERROR: claude binary not found"; exit 0; }

# Python runner. Prefer `uv run --script` (self-contained, pinned Python via the
# scripts' PEP 723 headers) so we don't depend on whatever `python3` resolves to —
# e.g. a pyenv shim that may be absent in a minimal-PATH hook context. Fall back to
# system python3 on machines without uv.
UV="$(command -v uv 2>/dev/null || true)"
[ -z "$UV" ] && [ -x "$HOME/.local/bin/uv" ] && UV="$HOME/.local/bin/uv"
if [ -n "$UV" ]; then PYRUN=("$UV" run --script); else PYRUN=(python3); fi

mkdir -p "$WEEKLY_DIR"

# Window: everything since the last review (catch-up — covers multi-week gaps),
# else the last 7 days on the very first run. This week's own note is excluded
# so a FORCE regeneration — or a same-week note synced from another machine —
# can't shrink the window to hours.
LAST_REVIEW="$(find "$WEEKLY_DIR" -name '*.md' -type f 2>/dev/null | grep -v "/$WEEK-review\.md\$" | sort | tail -1 || true)"
if [ -n "$LAST_REVIEW" ]; then
  SINCE=(-newer "$LAST_REVIEW"); WINDOW="since last review ($(basename "$LAST_REVIEW"))"
else
  SINCE=(-mtime -7); WINDOW="last 7 days"
fi

# Collect sources within the window.
SRC="$(mktemp)"
{
  echo "### Source window: $WINDOW"
  echo; echo "### Obsidian Sessions"
  find "$SESSIONS_DIR" -name '*.md' "${SINCE[@]}" 2>/dev/null | sort | while read -r f; do
    echo; echo "--- FILE: $(basename "$f") ---"; cat "$f"
  done
  echo; echo "### Local memories"
  find "$HOME"/.claude/projects/*/memory -type f "${SINCE[@]}" 2>/dev/null | sort | while read -r f; do
    echo; echo "--- FILE: $f ---"; cat "$f"
  done
  echo; echo "### Local session recaps"
  find "$HOME/.claude/recaps/sessions" -name '*.md' "${SINCE[@]}" 2>/dev/null | sort | while read -r f; do
    echo; echo "--- FILE: $(basename "$f") ---"; cat "$f"
  done
  # GitHub activity: merged PRs + closed issues since the window start, from the
  # repos listed (space-separated) in DIGEST_GITHUB_REPOS. Optional — skipped when
  # unset or gh is missing/unauthenticated. PR bodies ride along so their embedded
  # screenshots (markdown images) can be carried into the digest.
  if [ -n "${DIGEST_GITHUB_REPOS:-}" ] && command -v gh >/dev/null 2>&1; then
    if [ -n "$LAST_REVIEW" ]; then
      GH_SINCE="$(date -r "$(stat -f %m "$LAST_REVIEW")" +%F)"
    else
      GH_SINCE="$(date -v-7d +%F)"
    fi
    echo; echo "### GitHub activity since $GH_SINCE (merged PRs / closed issues)"
    for repo in $DIGEST_GITHUB_REPOS; do
      echo; echo "--- REPO: $repo — merged PRs ---"
      gh pr list --repo "$repo" --state merged --search "merged:>=$GH_SINCE" \
        --json number,title,url,mergedAt,body \
        --template '{{range .}}PR #{{.number}}: {{.title}} ({{.url}}, merged {{.mergedAt}}){{"\n"}}{{.body}}{{"\n\n"}}{{end}}' \
        2>>"$LOG" || true
      echo; echo "--- REPO: $repo — closed issues ---"
      gh issue list --repo "$repo" --state closed --search "closed:>=$GH_SINCE" \
        --json number,title,url,closedAt,body \
        --template '{{range .}}Issue #{{.number}}: {{.title}} ({{.url}}, closed {{.closedAt}}){{"\n"}}{{.body}}{{"\n\n"}}{{end}}' \
        2>>"$LOG" || true
    done
  fi
  # Images added to the vault within the window — listed as paths so the
  # summarizer can embed the relevant ones (the emailer inlines local files).
  echo; echo "### Vault images added this week (local paths)"
  find "$VAULT" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \
    -o -iname '*.gif' -o -iname '*.webp' \) -not -path '*/.obsidian/*' \
    "${SINCE[@]}" 2>/dev/null | sort
} > "$SRC"

# Pre-scrub sources (defense in depth), then cap size. Scrub to a FILE and
# truncate from the file: piping the scrubber straight into `head -c` sends it
# SIGPIPE at the cap, which under `set -o pipefail` used to kill the whole
# script silently — every busy week's digest died right here.
SRC_FULL="$(mktemp)"
SRC_SCRUBBED="$(mktemp)"
if ! "${PYRUN[@]}" "$SCRUB" < "$SRC" > "$SRC_FULL" 2>>"$LOG"; then
  alert crit "Weekly digest: PII scrub failed — no note written."
  exit 0
fi
head -c 250000 "$SRC_FULL" > "$SRC_SCRUBBED"
FULL_BYTES="$(wc -c < "$SRC_FULL" | tr -d ' ')"
if [ "$FULL_BYTES" -gt 250000 ]; then
  log "sources truncated to 250000 bytes (full size: $FULL_BYTES)"
  printf '\n### NOTE: sources were truncated at the 250KB cap; sections near the end may be incomplete.\n' >> "$SRC_SCRUBBED"
fi
if [ ! -s "$SRC_SCRUBBED" ]; then log "no source content in window; skipping"; exit 0; fi

read -r -d '' PROMPT <<EOF || true
You are generating a WEEKLY REVIEW note for an Obsidian "second brain" vault that SYNCS off-device.
Below are this week's Claude session recaps, memory notes, and GitHub activity (merged PRs and
closed issues, when configured). Summarize what was worked on, decisions made, durable lessons
learned, and open threads for next week. Fold shipped PRs/issues into the narrative — what
landed and why it matters — rather than listing them mechanically; link each PR/issue you
mention using its URL from the sources.

IMAGES: sources may include markdown images inside PR bodies (https URLs) and a list of local
vault image paths. Where an image genuinely illustrates the week's work (shipped UI,
before/after), include it with markdown image syntax and the EXACT URL or path unchanged,
on its own line, with a one-line caption above it. At most 6 images. Never invent, alter,
or guess an image reference — only use ones present in the sources.

CRITICAL — privacy: this file leaves the device. REDACT all personal data as you write:
- People's full names -> first name or role ("a teammate", "the reviewer")
- Emails, phone numbers, street addresses, government IDs, financial/account/health info
- API keys, tokens, passwords, secrets of any kind
Keep work content (ticket IDs, repo names, technical detail). When unsure, redact.

OUTPUT — output ONLY the note. No preamble, no commentary, no code fences. Begin with this
YAML frontmatter, then the sections shown:
---
type: weekly-review
date: ${TODAY}T00:00:00.000Z
week: ${WEEK}
tags: [weekly-review, memory-digest]
lookback: 7d
---

# Weekly Review — ${WEEK}

## Highlights / What I worked on
## Decisions
## Durable lessons
## Open threads / Next week

Source notes follow:

EOF

OUT_RAW="$(mktemp)"
if ! { printf '%s' "$PROMPT"; cat "$SRC_SCRUBBED"; } \
      | CLAUDE_WEEKLY_DIGEST=1 "$CLAUDE_BIN" -p --model sonnet > "$OUT_RAW" 2>>"$LOG"; then
  alert crit "Weekly digest generation failed (claude -p). No note written."; exit 0
fi

# Keep from the first frontmatter '---' onward (drop any stray preamble).
OUT_PRE="$(mktemp)"
awk 'f{print} /^---[[:space:]]*$/{if(!f){f=1; print}}' "$OUT_RAW" > "$OUT_PRE"
[ -s "$OUT_PRE" ] || cp "$OUT_RAW" "$OUT_PRE"

# Final deterministic scrub immediately before writing into the synced vault.
# Scrub to a temp first so a scrub failure can't leave a truncated half-note
# in the vault (the redirect would truncate OUT_FILE before scrub even ran).
OUT_SCRUB="$(mktemp)"
if ! "${PYRUN[@]}" "$SCRUB" < "$OUT_PRE" > "$OUT_SCRUB" 2>>"$LOG"; then
  alert crit "Weekly digest: final scrub failed — no note written."
  exit 0
fi
cp "$OUT_SCRUB" "$OUT_FILE"
log "wrote weekly review: $OUT_FILE"

# Email delivery (Gmail SMTP; app password in macOS Keychain). Headless-safe.
# The note is already saved to Obsidian above, so email failure never loses data.
# NB: the `|| rc=$?` keeps a non-zero emailer exit from tripping `set -e` mid-assignment,
# which previously aborted the script before the case below could log/alert the reason.
rc=0
EMAIL_ERR="$("${PYRUN[@]}" "$EMAILER" "Weekly Review — $WEEK" < "$OUT_FILE" 2>&1 >/dev/null)" || rc=$?
case "$rc" in
  0) log "emailed weekly review" ;;
  3) log "email skipped — not configured ($EMAIL_ERR)"
     alert warn "Digest saved to Obsidian but not emailed yet — set up the Gmail app password (one-time)." ;;
  *) alert crit "Weekly digest FAILED to email: ${EMAIL_ERR:-unknown}. The note is in Obsidian." ;;
esac
