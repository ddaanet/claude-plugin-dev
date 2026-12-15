## Open decisions

- Inbox brief `inbox/2026-12-10-brief-session-start-runner.md` (a shared
  session-start runner for harnesses without SessionStart, e.g. Vibe): (1) does
  it belong in `plugin-dev/`, shipped to every vendoring plugin? Default yes;
  the alternative is a separate small repo plugins vendor. (2) promote it into
  `plans/` now? Default no, wait for (1). Vibe 3.0.1 scans project skills at
  `<root>/.vibe/skills` and `<root>/.agents/skills` (root only, no recursion);
  unchecked: whether `trusted_folders.toml` gates them, whether a skill is
  invocable by name, what the command sandbox lets entries write.
- Review finding on `0dd227a`: a justfile naming a directory with no manifest
  makes both dogfood hooks exit silently while `sync` refuses loudly. Add a
  human-only `systemMessage` when the variable is set and names no manifest?
  Default yes; it adds output surface, so it needs a go-ahead.

## Remaining

- Triage the inbox brief once decision (1) is answered: promote into `plans/`
  with the Vibe findings, or delete.
