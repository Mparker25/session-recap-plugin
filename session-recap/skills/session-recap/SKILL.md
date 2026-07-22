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
   `state.json` (one level up from `$CLAUDE_JOB_DIR`) records the authoritative `sessionId` —
   read it instead of guessing from `pwd`:

   ```bash
   if [ -n "$CLAUDE_JOB_DIR" ]; then
     STATE_JSON="$(dirname "$CLAUDE_JOB_DIR")/state.json"
     [ -f "$STATE_JSON" ] && SESSION_ID=$(python3 -c "import json;print(json.load(open('$STATE_JSON')).get('sessionId',''))" 2>/dev/null)
   fi
   ```

   If `$SESSION_ID` resolved, the transcript is the file named `$SESSION_ID.jsonl` (search under
   `~/.claude/projects/*/` for it if `$DIR` doesn't contain it directly — the slug can differ from
   `$DIR` when the job's cwd moved mid-session, e.g. via a worktree switch). Use that file directly;
   skip straight to step 2.

   **c. Otherwise, list every candidate and verify by content — do not blindly take the newest by
   mtime.** Multiple sessions (including other background jobs) can write into the same slug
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
