---
description: Configure the session-recap weekly email digest — sets the Obsidian vault, sender/recipient, and Keychain service in ~/.claude/weekly-digest.conf.
---

# /session-recap:setup

Configure the **optional** weekly memory-digest email. The core `/session-recap`
recap needs no setup — this is only for the weekly digest + email. No addresses
are baked into the plugin, so this is how each machine supplies its own.

Do this:

1. Read the current config if present: `~/.claude/weekly-digest.conf` (shell
   `KEY="value"` lines). Use any existing values as the defaults you offer.

2. Ask the user for these (offer the defaults; accept blanks):
   - **Obsidian vault folder** (`SECOND_BRAIN_VAULT`) — where the weekly review
     note is written. Default `$HOME/Documents/Second Brain`. If they don't use
     Obsidian, that's fine — the note write is skipped when the folder is absent.
   - **Sender Gmail address** (`DIGEST_EMAIL_FROM`) — **leave blank to disable
     email** (the digest still writes the Obsidian note).
   - **Recipient address** (`DIGEST_EMAIL_TO`) — default to the sender.
   - **Keychain service name** (`DIGEST_KEYCHAIN_SERVICE`) — default
     `gmail-digest-app-password`.

3. Write `~/.claude/weekly-digest.conf` (create `~/.claude` if needed) with
   exactly these lines, values quoted, then `chmod 600` it:
   ```
   SECOND_BRAIN_VAULT="…"
   DIGEST_EMAIL_FROM="…"
   DIGEST_EMAIL_TO="…"
   DIGEST_KEYCHAIN_SERVICE="…"
   ```

4. If a sender was given, the Gmail **App Password** must go in the macOS
   Keychain — never into a file, and **never handled by you**. Hand the user
   this one command to run themselves (tell them to paste it with a leading `!`
   in Claude Code, or run it in a terminal). It prompts for the password without
   echoing — substitute the real sender/service:
   ```
   security add-generic-password -U -T /usr/bin/security -a "<sender>" -s "<service>" -w
   ```
   Use a Gmail **App Password** (https://support.google.com/accounts/answer/185833),
   not the account password.

5. Confirm what you wrote, then tell them: the digest runs gated on session
   start, or immediately with
   `FORCE=1 ~/.claude/scripts/weekly-memory-digest.sh`. No restart needed.

6. **Multiple machines syncing one vault?** Designate exactly ONE digest
   launcher so the machines don't race or overwrite each other's weekly note:
   write that machine's short hostname (`hostname -s`) as the only line of
   `<vault>/Config/digest-launcher-host.txt`. The file syncs with the vault, so
   every machine sees the same designation; non-launcher hosts skip digest
   generation automatically (session recaps still run everywhere). Pick the
   machine that has the Keychain app password. `FORCE=1` bypasses this gate for
   manual runs.

Do **not** attempt to store the app password yourself or send any email — only
write the config file and hand over the Keychain command.

> Prefer a terminal? The same thing, interactively:
> `~/.claude/scripts/setup-weekly-digest.sh`
> (or `${CLAUDE_PLUGIN_ROOT}/scripts/setup-weekly-digest.sh`).
