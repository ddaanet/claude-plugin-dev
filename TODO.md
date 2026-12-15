## Open decisions

- Inbox brief `inbox/2026-12-10-brief-session-start-runner.md` (a shared
  session-start runner for harnesses without SessionStart, e.g. Vibe): it ships
  in `plugin-dev/` to every vendoring plugin (decided). Vibe 3.0.1 scans project
  skills at `<root>/.vibe/skills` and `<root>/.agents/skills` (root only, no
  recursion); unchecked: whether `trusted_folders.toml` gates them, whether a
  skill is invocable by name, what the command sandbox lets entries write.

## Remaining

- Promote the inbox brief into `plans/` with the Vibe findings, when my human
  partner asks for the plan.
