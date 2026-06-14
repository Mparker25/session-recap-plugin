# session-recap (recap-kit)

A Claude Code plugin that turns each working session into permanent, well-placed lessons.

At the end of a session you run **`/session-recap`** (or just say "recap" / "wrap up"). It
reconstructs the session from its transcript, finds the efficient path vs. the path you actually
took plus the missteps fixed along the way, distills the durable lessons, and files them up a
**memory-promotion ladder**:

```
                          ┌─ project docs      project lesson + relevant doc → proposed diff (self-heal)
ephemeral → per-project   │
  (drop)    memory ───────┼─ global CLAUDE.md  recurs across ≥2 projects, OR severe → proposed diff
          (default home)  └─ hook              automatable "always/never do X" → proposed diff
```

Memory, metrics, and the anti-pattern index are written automatically under `~/.claude/`.
CLAUDE.md / hook / repo-doc changes are only ever **proposed as diffs** and applied on your approval.

## Install on another machine

```
/plugin marketplace add Mparker25/session-recap-plugin
/plugin install session-recap@recap-kit
```

Then run `/reload-plugins` (no full restart needed). That's it — the SessionStart hook bootstraps
everything else on first run.

> The marketplace name is `recap-kit`; the plugin name is `session-recap`. If you cloned this repo
> by hand instead, point the marketplace at the local path: `/plugin marketplace add /path/to/this/repo`.

## What you get

| Component | Path | Role |
|---|---|---|
| Skill | `session-recap/skills/session-recap/SKILL.md` | The `/session-recap` trigger — resolves the transcript and delegates to the agent. |
| Agent | `session-recap/agents/session-recap.md` | The five-phase recap engine (reconstruct → distill → recall/dedup → route/promote → write/report). |
| Command | `session-recap/commands/setup.md` | `/session-recap:setup` — configures the optional weekly email digest. |
| Hook | `session-recap/hooks/hooks.json` | SessionStart bootstrap + the gated weekly memory digest. |
| Scripts | `session-recap/scripts/` | `pii_scrub.py` (deterministic redactor), `weekly-memory-digest.sh`, `send_digest_email.py`, `setup-weekly-digest.sh`, `bootstrap.sh`. |
| Data home | `~/.claude/recaps/` | Where recaps, metrics, and the anti-pattern index land (seeded on first run). |

## What the bootstrap hook does (first session after install)

`scripts/bootstrap.sh` runs on SessionStart and is idempotent / never deletes:

1. Creates `~/.claude/recaps/sessions/`.
2. Installs the helper scripts (`pii_scrub.py`, `weekly-memory-digest.sh`, `send_digest_email.py`,
   `setup-weekly-digest.sh`) into `~/.claude/scripts/` (the agent references that stable path) —
   **only if absent**. It never overwrites an existing copy, so a machine where those scripts are
   authoritative / under active edit is left untouched. (To force a refresh, remove the old file or
   run with `FORCE_INSTALL=1`.)
3. Seeds `~/.claude/recaps/README.md` and a fresh `anti-patterns.md` if absent.
4. Fires the **weekly memory digest** in the background — it self-gates (skips unless ~a week has
   elapsed) and self-locks, so it's a no-op most of the time.

## Weekly digest setup (optional)

The weekly memory-digest email is **off until you configure it** — no addresses are baked into the
plugin. Run the setup command; it prompts you, writes the config, and hands you the one Keychain
command to run:

```
/session-recap:setup
```

…or run the interactive script in a terminal: `~/.claude/scripts/setup-weekly-digest.sh`.

Setup writes `~/.claude/weekly-digest.conf`:

| Key | Default | Meaning |
|---|---|---|
| `SECOND_BRAIN_VAULT` | `$HOME/Documents/Second Brain` | Obsidian vault for the weekly note and the recap's per-session copy. **If the folder doesn't exist, those writes skip silently.** |
| `DIGEST_EMAIL_FROM` | _(none — required to email)_ | Sender Gmail address. Blank = email disabled. |
| `DIGEST_EMAIL_TO` | _(sender)_ | Recipient address. |
| `DIGEST_KEYCHAIN_SERVICE` | `gmail-digest-app-password` | macOS Keychain item holding the sender's Gmail [App Password](https://support.google.com/accounts/answer/185833). |

The App Password is stored only in the macOS Keychain, never in a file:

```
security add-generic-password -U -T /usr/bin/security -a "<sender>" -s "gmail-digest-app-password" -w
```

Until both a sender and its Keychain password are set, the digest still writes the Obsidian note and
just skips the email. The core `/session-recap` recap needs none of this. To disable the digest
entirely, set `SESSION_RECAP_NO_DIGEST=1` in your environment.

## Usage

- End-of-session: `/session-recap`, or say "recap", "wrap up", or "what did we learn".
- The agent writes memory/metrics/anti-patterns autonomously and surfaces any CLAUDE.md / hook /
  doc changes as proposed diffs for you to approve.

## License

MIT — see [LICENSE](LICENSE).
