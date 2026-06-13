# ~/.claude/recaps — session-recap data home

Artifacts written by the **session-recap** agent (`/session-recap`). This dir is the data home and
the intended API for a future Mac/web dashboard tracking Claude usage and recurring mistakes. It is
also source material for the *"Memory Promotion Ladder"* write-up.

## Files

| File | What | Written |
|---|---|---|
| `metrics.jsonl` | One JSON object per recap — efficiency metrics for the dashboard. | append-only |
| `anti-patterns.md` | Running, deduped index of recurring missteps with counts + last-seen. | updated in place |
| `sessions/<session_id>.md` | The human-readable recap for one session. | one per recap |

## `metrics.jsonl` schema (one object per line)

```json
{
  "session_id": "...", "project": "<short label>", "date": "YYYY-MM-DD",
  "goal": "one-line goal",
  "user_turns": 0, "assistant_turns": 0, "tool_calls": 0,
  "tool_errors": 0, "error_fix_cycles": 0, "files_touched": 0,
  "detour_cost": { "estimate": "low|medium|high", "note": "..." },
  "lessons_filed": 0,
  "promotions": { "project_docs": 0, "claude_md": 0, "hooks": 0 }
}
```

`error_fix_cycles` = times a tool error was followed by a corrected retry. Dates come from the
session, never generated at write time.

## `anti-patterns.md` entry format

```
## <short anti-pattern title>
- count: 3 · last_seen: YYYY-MM-DD · projects: Web, Web-extensions
- pattern: <what keeps going wrong>
- correct: <the right approach>
```

## The promotion ladder (how lessons flow)

```
                          ┌─ project docs      project lesson + relevant doc → proposed diff (self-heal)
ephemeral → per-project   │
  (drop)    memory ───────┼─ global CLAUDE.md  recurs across ≥2 projects, OR severe → proposed diff
          (default home)  └─ hook              automatable "always/never do X" → proposed diff
```

- Per-project memory lives in `~/.claude/projects/<slug>/memory/` (recap-managed entries carry
  `metadata.source: recap` + `occurrences` / `seen_in_projects` tracking).
- Memory + metrics + anti-patterns are written autonomously. CLAUDE.md, hooks, and repo docs are
  proposed as diffs and applied only on approval.

See `~/.claude/agents/session-recap.md` for the full pipeline.
