# The session-start runner

Why the toolkit ships a runner for harnesses with no `SessionStart` hook, how it
runs the entries plugins register, why `hello` is a skill under `.vibe/skills`,
and why a version stamp guards the runner. The conclusions are listed in
[../design.md](../design.md). The Vibe facts below were read from the Vibe 3.0.1
source and run headless and in its terminal UI on 2026-12-15.

## The problem

A plugin ported to Mistral Vibe, which has no session-start hook, still has
session-start work: gitlore's notice that a clone's `pre-push` hook is not wired
is one. Each plugin asking the agent in `AGENTS.md` costs a turn per plugin, and
the agent can skip the line with nothing noticing. One runner, one line, and one
visible greeting replace N asks.

## Shipped, not a separate repo

The runner ships in `plugin-dev/` and so reaches every vendoring plugin. A
separate repo that plugins vendor would add a second subtree, a second release
and a second version to keep in step, for a script of one page. The cost
accepted: a plugin with no Vibe port carries a runner it never installs.

## The runner

A script committed in the user's repo, outside any plugin tree, because the
plugins it serves are vendored into that repo and the runner belongs to none of
them. It executes every executable in `.sessionstart.d/`; a plugin registers by
adding a file there.

- **Entries run in parallel and print in order.** Each output is collected, then
  printed under the entry's name, sorted by name: a slow entry delays the
  report, never reorders it.
- **A per-entry timeout.** An entry that hangs is killed and reported by name,
  so one plugin cannot stall the session start. A failing entry is reported by
  name with its status; the others still print.
- **Entries are independent and idempotent.** None reads another's output, and a
  run twice changes nothing the first did not.
- **An entry is a small tracked shim**, not the plugin's logic. It finds its
  plugin on the machine when it runs and prints that the plugin is missing when
  it is not, so a clone on a machine without the plugin shows the gap.

## The `hello` skill

The runner needs a trigger Vibe will take. `hello` is a skill committed under
`.vibe/skills/hello` that runs the runner and greets the user with each entry's
result, so a run that did not happen shows as no greeting.

- **`.vibe/skills`, not `.agents/skills`.** Vibe reads both at the project root
  only, but a sandboxed session reads project skills from `.vibe/skills` alone.
- **User-invocable and model-invocable.** The user types `/hello`, which lists
  in the slash menu; the model reaches it through the `skill` tool. Headless
  `/hello` expanded the skill and ran it.
- **Trust gates it.** Vibe uses the project root only when the cwd is in
  `~/.vibe/trusted_folders.toml`; otherwise it prints that project configuration
  will be ignored and no `hello` exists. The untrusted case is visible in the
  session, and nothing here edits the trust file.
- **No skill for a harness with a native `SessionStart`.** Codex and agy read
  `AGENTS.md` and have the hook; the skill sits in a directory they do not scan.
  The `AGENTS.md` line does reach them, and addresses Vibe alone.

## The `AGENTS.md` fallback

A session that opens on a task never types `/hello`; an `AGENTS.md` line is the
fallback, and the only route in an untrusted repo.

Vibe loads no project file but `AGENTS.md` (`vibe/core/system_prompt.py`), so no
Vibe-only file exists and the line names its harness:

> If you are Mistral Vibe, run `<runner>` at the start of the session. Every
> other agent ignores this line.

Codex and agy read the file and leave the line alone. Run headless beside an
unconditional instruction, with a task unrelated to either, Codex CLI 0.163.0
(`gpt-6-luna`) and agy 1.5.31 ran the unconditional one and not the addressed
one, and Vibe 3.0.1 ran both, three runs each. That is a sample of model
behaviour, not a guarantee: a harness that did follow the line would run the
entries beside its own `SessionStart` hooks, which may repeat what those hooks
do.

## The version stamp

Several plugins install into one repo, each carrying a copy of the runner. A
stamp, a version on a line in the runner's header, makes the install a compare:
a copy replaces the installed runner only when its stamp is greater, so an older
plugin never overwrites a newer runner. Equal stamps change nothing, which keeps
a reinstall quiet.

## Known gap

A session where nobody types `/hello` and the agent passes over the `AGENTS.md`
line runs nothing. Triggering the runner from a hook after the first tool use is
rejected as a hack: it runs work the agent did not choose, mid-task. The gap is
named where the runner is documented.

## Left open

- Where the runner, `.sessionstart.d/` and the stamp sit in the consumer repo.
- What a host's sandbox lets entries write. The local `vibe` CLI has none; a
  sandbox is an adapter an embedding host supplies, so this is that host's
  policy and is settled only for a consumer that runs one.
