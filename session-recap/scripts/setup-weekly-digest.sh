#!/usr/bin/env bash
# Interactive setup for the session-recap weekly digest.
#
# Writes ~/.claude/weekly-digest.conf (sourced by weekly-memory-digest.sh) and,
# optionally, stores the Gmail App Password in the macOS Keychain. Re-run any
# time to change values; existing values are offered as defaults.
#
# No addresses are baked into the plugin — this is how each machine supplies its
# own. The core /session-recap recap needs none of this; it's only for the
# optional weekly digest + email.
set -euo pipefail

CONF="$HOME/.claude/weekly-digest.conf"
mkdir -p "$HOME/.claude"

# Load current values (if any) to offer as defaults.
SECOND_BRAIN_VAULT=""; DIGEST_EMAIL_FROM=""; DIGEST_EMAIL_TO=""; DIGEST_KEYCHAIN_SERVICE=""
DIGEST_GITHUB_REPOS=""
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF" || true

DEF_VAULT="${SECOND_BRAIN_VAULT:-$HOME/Documents/Second Brain}"
DEF_SVC="${DIGEST_KEYCHAIN_SERVICE:-gmail-digest-app-password}"

echo "session-recap · weekly digest setup"
echo "Press Enter to accept each [default]. Leave the sender blank to disable email."
echo

ask() { # ask VAR "prompt" "default"
  local __var="$1" __prompt="$2" __def="${3:-}" __ans
  if [ -n "$__def" ]; then read -r -p "$__prompt [$__def]: " __ans
  else read -r -p "$__prompt: " __ans; fi
  printf -v "$__var" '%s' "${__ans:-$__def}"
}

ask VAULT "Obsidian vault folder (weekly review note)" "$DEF_VAULT"
ask FROM  "Gmail address to send the digest FROM" "${DIGEST_EMAIL_FROM:-}"
ask TO    "Email address to send the digest TO"   "${DIGEST_EMAIL_TO:-${FROM:-}}"
ask SVC   "macOS Keychain service name for the app password" "$DEF_SVC"
ask REPOS "GitHub repos for PR/issue context, space-separated owner/name (blank = off)" \
          "${DIGEST_GITHUB_REPOS:-}"

umask 077
cat > "$CONF" <<EOF
# session-recap weekly-digest config — written by setup-weekly-digest.sh
# Sourced by weekly-memory-digest.sh. Safe to edit by hand.
SECOND_BRAIN_VAULT="$VAULT"
DIGEST_EMAIL_FROM="$FROM"
DIGEST_EMAIL_TO="$TO"
DIGEST_KEYCHAIN_SERVICE="$SVC"
# Merged PRs + closed issues from these repos are folded into the digest
# (needs an authenticated \`gh\`; blank disables the GitHub section).
DIGEST_GITHUB_REPOS="$REPOS"
EOF
chmod 600 "$CONF"
echo
echo "Wrote $CONF"

if [ -n "$FROM" ]; then
  echo
  echo "Email enabled. The Gmail App Password lives in the macOS Keychain (never a file)."
  echo "Store it with (prompts for the password, no echo):"
  echo
  echo "  security add-generic-password -U -T /usr/bin/security -a \"$FROM\" -s \"$SVC\" -w"
  echo
  read -r -p "Store it now? [y/N]: " yn
  case "${yn:-N}" in
    y|Y) security add-generic-password -U -T /usr/bin/security -a "$FROM" -s "$SVC" -w \
           && echo "Stored ✓" || echo "Skipped/failed — re-run the command above any time." ;;
    *)   echo "Skipped — run the command above when ready." ;;
  esac
else
  echo "Email left disabled (no sender). The digest still writes the Obsidian note."
fi

echo
echo "Done. The digest runs gated on session start, or now with:"
echo "  FORCE=1 \"\$HOME/.claude/scripts/weekly-memory-digest.sh\""
