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

Then restart Claude Code. That's it — the SessionStart hook bootstraps everything else on first run.

> The marketplace name is `recap-kit`; the plugin name is `session-recap`. If you cloned this repo
> by hand instead, point the marketplace at the local path: `/plugin marketplace add /path/to/this/repo`.

## What you get

| Component | Path | Role |
|---|---|---|
| Skill | `session-recap/skills/session-recap/SKILL.md` | The `/session-recap` trigger — resolves the transcript and delegates to the agent. |
| Agent | `session-recap/agents/session-recap.md` | The five-phase recap engine (reconstruct → distill → recall/dedup → route/promote → write/report). |
| Hook | `session-recap/hooks/hooks.json` | SessionStart bootstrap + the gated weekly memory digest. |
| Scripts | `session-recap/scripts/` | `pii_scrub.py` (deterministic redactor), `weekly-memory-digest.sh`, `send_digest_email.py`, `bootstrap.sh`. |
| Data home | `~/.claude/recaps/` | Where recaps, metrics, and the anti-pattern index land (seeded on first run). |

## What the bootstrap hook does (first session after install)

`scripts/bootstrap.sh` runs on SessionStart and is idempotent / never deletes:

1. Creates `~/.claude/recaps/sessions/`.
2. Installs `pii_scrub.py`, `weekly-memory-digest.sh`, `send_digest_email.py` into
   `~/.claude/scripts/` (the agent references that stable path) — **only if absent**. It never
   overwrites an existing copy, so a machine where those scripts are authoritative / under active
   edit is left untouched. (To force a refresh, remove the old file or run with `FORCE_INSTALL=1`.)
3. Seeds `~/.claude/recaps/README.md` and a fresh `anti-patterns.md` if absent.
4. Fires the **weekly memory digest** in the background — it self-gates (skips unless ~a week has
   elapsed) and self-locks, so it's a no-op most of the time.

## Optional configuration (all have sensible defaults)

Set these as env vars (e.g. in your shell profile) to override:

| Var | Default | Used by |
|---|---|---|
| `SECOND_BRAIN_VAULT` | `$HOME/Documents/Second Brain` | Where the recap writes a scrubbed Obsidian copy. **If the dir doesn't exist, the step is skipped silently** — so you can ignore this entirely. |
| `DIGEST_SENDER` | `you@example.com` | Weekly-digest email sender. |
| `DIGEST_RECIPIENT` | `malik.bernard.parker@gmail.com` | Weekly-digest email recipient. |
| `DIGEST_KEYCHAIN_SERVICE` | `gmail-digest-app-password` | macOS Keychain item holding the Gmail app password. |
| `SESSION_RECAP_NO_DIGEST` | _(unset)_ | Set to any value to disable the weekly digest entirely. |

The weekly digest and email are **opt-in by configuration**: until the Obsidian vault exists and the
Gmail app password is in the Keychain, those steps no-op silently. The core `/session-recap` workflow
works with zero setup.

### One-time email setup (only if you want the weekly digest emailed)

```
security add-generic-password -U -T /usr/bin/security \
  -a "$DIGEST_SENDER" -s gmail-digest-app-password -w
```

(macOS only; uses a Gmail [App Password](https://support.google.com/accounts/answer/185833).)

## Usage

- End-of-session: `/session-recap`, or say "recap", "wrap up", or "what did we learn".
- The agent writes memory/metrics/anti-patterns autonomously and surfaces any CLAUDE.md / hook /
  doc changes as proposed diffs for you to approve.

## License

MIT — see [LICENSE](LICENSE).
