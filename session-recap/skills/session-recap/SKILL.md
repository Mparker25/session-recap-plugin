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

1. **Resolve the transcript path.** Compute the project slug from the current working directory by
   replacing `/` with `-` (e.g. `/Users/you/Projects/app` → `-Users-you-Projects-app`). Find the
   current session's transcript — the newest `*.jsonl` under
   `~/.claude/projects/<slug>/` (search recursively; the file may be `<sessionId>/transcript.jsonl`
   or `<id>.jsonl` depending on version):

   ```bash
   SLUG=$(pwd | sed 's#/#-#g')
   DIR="$HOME/.claude/projects/$SLUG"
   TRANSCRIPT=$(ls -t "$DIR"/**/*.jsonl "$DIR"/*.jsonl 2>/dev/null | head -1)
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
