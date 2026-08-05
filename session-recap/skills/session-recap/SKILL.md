---
name: session-recap
description: Close-session retrospective. Resolve the current session transcript and run the
  session-recap agent to distill durable lessons and file them up the memory promotion ladder.
  Use when wrapping up a session or when the user says "recap", "wrap up", or "what did we learn".
---

# /session-recap

Thin trigger for the **session-recap** agent. Your job is only to gather the few things the agent
can't resolve for itself, then delegate. Do **not** do the analysis yourself.

## Steps

1. **Resolve the transcript path — verify by content, never trust a computed guess alone.**

   **a. Compute the slug correctly.** Collapse `/.` into `--` *before* collapsing plain `/` into
   `-` — this order matters. A cwd containing a dot-directory segment (e.g. a git worktree at
   `.claude/worktrees/<name>`) is mis-flattened by a naive `sed 's#/#-#g'`, which silently produces
   a *different, wrong-but-real* project directory instead of failing loudly. This exact bug has
   caused wrong-transcript incidents across multiple projects.

   ```bash
   SLUG=$(pwd | sed 's#/\.#--#g; s#/#-#g')
   DIR="$HOME/.claude/projects/$SLUG"
   ```

   **b. If this is a background job, prefer its own state over any slug guess.** The job's
   `state.json` — **inside `$CLAUDE_JOB_DIR`**, alongside `timeline.jsonl` and `tmp/` — records the
   authoritative `sessionId`. Read it instead of guessing from `pwd`:

   ```bash
   if [ -n "$CLAUDE_JOB_DIR" ]; then
     STATE_JSON="$CLAUDE_JOB_DIR/state.json"
     # Fallback for any older/other layout that stored it one level up.
     [ -f "$STATE_JSON" ] || STATE_JSON="$(dirname "$CLAUDE_JOB_DIR")/state.json"
     [ -f "$STATE_JSON" ] && SESSION_ID=$(python3 -c "import json;print(json.load(open('$STATE_JSON')).get('sessionId',''))" 2>/dev/null)
   fi
   ```

   Silent failure here is the real hazard: if this lookup finds nothing it falls through to the
   mtime-guessing branch in **c**, which is exactly the branch that causes wrong-transcript
   incidents. If `$CLAUDE_JOB_DIR` is set but no `state.json` resolves, say so before continuing
   rather than quietly guessing.

   If `$SESSION_ID` resolved, the transcript is the file named `$SESSION_ID.jsonl` (search under
   `~/.claude/projects/*/` for it if `$DIR` doesn't contain it directly — the slug can differ from
   `$DIR` when the job's cwd moved mid-session, e.g. via a worktree switch). **Content-verify it
   before use — a resolved sessionId is NOT proof.** `/clear` starts a new session file while the
   job's `state.json` keeps the original id, so `$SESSION_ID.jsonl` can be a small, days-stale,
   wrong-but-real transcript (observed 2026-08-05: state.json pointed at a 42KB two-day-old file
   while the true transcript was 25MB under a worktree slug). Grep it for a
   `$CLAUDE_JOB_DIR`-prefixed path this job itself issued; only if that matches, use it and skip
   to step 2.

   **b2. If the state.json file fails verification (or is missing), fingerprint-search — do NOT
   fall through to mtime guessing.** The job's own tool calls are the one signal no other session
   can carry; search every project transcript for them directly:

   ```bash
   grep -rl "$CLAUDE_JOB_DIR" ~/.claude/projects/*/*.jsonl 2>/dev/null
   ```

   The true transcript is usually the unique match. If several match (long jobs can be split by
   compaction), prefer the one under the slug of the session's current or most recent cwd and
   confirm with a second session-distinctive fingerprint before proceeding. Mtime ordering has
   produced a wrong-but-plausible top candidate in 5+ documented incidents and has never once been
   the faster path — for background jobs, treat step **c** as unreachable.

   **c. Non-job sessions only (no `$CLAUDE_JOB_DIR` to fingerprint): list every candidate and
   verify by content — do not blindly take the newest by mtime.** Multiple sessions (including other background jobs) can write into the same slug
   directory concurrently, and a stale or concurrent session's file can easily have a newer mtime
   than your own at any given moment:

   ```bash
   ls -t "$DIR"/**/*.jsonl "$DIR"/*.jsonl 2>/dev/null
   ```

   **A wrong file can resolve to a DIFFERENT, REAL, CURRENTLY-RUNNING session — not just a stale
   one.** Its recap will look completely normal and internally coherent, so "the output seems fine"
   is not a valid check; you must verify before the deep-dive, not after reading the result.
   Before trusting the top candidate, confirm its content actually matches this conversation:
   grep it for something you know is distinctive to *this* session's own actions — a
   `$CLAUDE_JOB_DIR`-prefixed tool-call path is the strongest signal (it only appears in tool calls
   this job itself issued), stronger than a keyword grep alone, since a transcript can *reference*
   another job's output (a pasted `git log`, a `gh pr view` result, a notification) without having
   produced it. If the top candidate doesn't match, check the next candidate by mtime, or tell the
   user you can't resolve the transcript unambiguously and ask them to confirm which one is theirs.

   ```bash
   TRANSCRIPT=<the file you verified above>
   TODAY=$(date +%F)
   echo "transcript=$TRANSCRIPT"; echo "slug=$SLUG"; echo "today=$TODAY"
   ```

   If no transcript is found, tell the user and stop.

2. **Ensure the artifacts dir exists** (first run only):
   `mkdir -p ~/.claude/recaps/sessions`.

3. **Delegate to the agent.** Spawn the `session-recap` agent (via the Agent/Task tool, or by
   addressing `@agent-session-recap`) and pass it, in the prompt: the resolved `transcript_path`,
   `project_slug`, `project_root` (the cwd), and `today`. Tell it to run its full five-phase recap.

4. **Handle its proposals.** The agent writes memory/metrics/anti-patterns autonomously and returns
   any **CLAUDE.md / hook / project-doc** changes as proposed diffs in a "⚠️ Proposed changes"
   section. Surface those to the user and apply each only on explicit approval. Do not apply repo or
   global-config changes without an OK.
