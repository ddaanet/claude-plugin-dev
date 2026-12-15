# Session-start runner for harnesses without SessionStart

Prospective. Ships in `plugin-dev/` to every vendoring plugin (decided by my
human partner, 2026-12-15); a separate repo plugins vendor was the alternative.
Origin: a brief from a gitlore session, 2026-12-10, whose design was a proposal
to verify. Consumer waiting: gitlore, for its notice that a clone's `pre-push`
hook is not wired.

## Problem

Plugins ported to a harness with no session-start hook (Mistral Vibe) each need
their session-start work run. Each one asking the agent in `AGENTS.md` costs a
turn per plugin, and the agent can skip it with nothing noticing.

## Wanted

- A runner committed in the user's repo, executing every executable in
  `.sessionstart.d/`. A plugin registers by adding a file there.
- Entries run in parallel; output prints sequentially, ordered by entry name,
  each under its name. A per-entry timeout; a failed entry reported by name.
- Entries do not depend on each other and are safe to run twice.
- Each entry is a small tracked shim that finds its plugin on the machine when
  it runs and says so when the plugin is missing.
- A `hello` skill, committed in the repo, runs the runner and greets the user
  with each entry's result, so a run that did not happen is visible. An
  `AGENTS.md` line is the fallback for a session that opens on a task.
- Several plugins install into one repo: an older copy of the runner never
  overwrites a newer one.

## Constraint

No `hello` skill for any harness with a native SessionStart. Neither the skill
nor the `AGENTS.md` line may reach one: Codex and agy read `AGENTS.md` and have
SessionStart. The line names the harness it applies to or lives in a file only
that harness reads, and the skill sits in a directory the others do not scan.

## Known gap, left open

A session where nobody types `/hello` and the agent passes over the `AGENTS.md`
line runs nothing. Name it where the runner is documented; triggering the runner
from a hook after the first tool use is rejected as a hack.

## Checked

Read from the Vibe 3.0.1 source (`uv tool` install), 2026-12-15; none run live.

- Project skills are read at `<root>/.vibe/skills` and `<root>/.agents/skills`,
  root only, no recursion (`find_local_config_dirs`).
- Trust gates them: the project root is used only when the cwd is in
  `~/.vibe/trusted_folders.toml` (`_trusted_workdir`). In an untrusted repo no
  `hello` skill is found, so the `AGENTS.md` fallback is the only route there.
- A skill is invocable by name two ways: the model through the `skill` tool
  (`name` from the available skills), and the user as `/<name>` when the skill
  is `user_invocable`, the default (ACP command controller). Not found: where
  the terminal UI under `vibe/cli` binds `/<name>`; the live check is below.
- No sandbox exists in the local `vibe` CLI. A sandbox is a `SandboxAdapter` an
  embedding host supplies (`mistralai_vibe_local_harness/vibe/_sandbox.py`), so
  what entries may write is that host's policy and is not in this package. A
  sandboxed session reads project skills only from `.vibe/skills`, not
  `.agents/skills` (`_READ_PROJECT_SOURCES`): put `hello` under `.vibe/skills`.

## Run live

Vibe 3.0.1 headless (`vibe --trust --auto-approve -p "/<name>"`) in a scratch
git repo, 2026-12-15, each skill writing a marker file.

- `/hello` from `.vibe/skills/hello` and `/hello2` from `.agents/skills/hello2`
  both ran: the slash form expands a project skill, markers written.
- Without `--trust` neither ran; Vibe prints "not trusted; project configuration
  (.agents/, .vibe/) will be ignored", so the untrusted case is visible in the
  session, and the run left `trusted_folders.toml` unchanged.
- The interactive terminal UI, driven through tmux: typing `/hel` lists `/hello`
  with its description in the slash menu, and `/hello` ran the skill and wrote
  its marker. The UI printed "Loaded 1 skill, ran 1 command".

## To check before designing

- What a host's sandbox lets entries write, only if a consumer runs one.

## Next

Take decisions late: settle the check above, then write the design as a
`docs/references/` node and the hub line, and the tasks as contracts.
