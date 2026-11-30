# Plan: the sandbox cannot write the vendored hook scripts

2026-11-30. Problem: `plans/2026-11-28-brief-hook-scripts-sandbox-writable.md`.
Approved direction: `install.sh` adds a sandbox `denyWrite` entry for
`./plugin-dev` (the vendored hook scripts). The dogfood copy needs none: the
probe (`reports/probe.md`, CC 2.1.332) found Claude Code already refuses a
sandboxed write into a loaded plugin root. Tasks are contracts.

Evidence, checked 2026-11-30:

- From code.claude.com/docs/en/sandboxing:
  - hooks run unsandboxed;
  - "hooks and config inside .git" are write-denied, so `version-guard.sh`'s
    `git` call needs no change;
  - filesystem arrays merge across scopes.
- `~/code/edify/.claude/settings.json` carries `"denyWrite": ["./plugin-dev"]`,
  and the probe confirms that the undocumented `./sub` spelling denies.
- The copy already refuses `Write` and `Edit`: the `pre-tool` hook denies them,
  and Claude Code's sensitive-file `ask` stops them
  (`docs/references/dogfood.md` "The problem it solves"). Bash bypasses both.
- The manual already has the human promote from their own shell
  (`toolkit/manual/dogfood.md`, `just dogfood`), and Claude Code's own refusal
  already enforces it.

## Contract

- **`install.sh`** adds `./plugin-dev` to `.sandbox.filesystem.denyWrite`, in
  the same jq pipeline as the hooks.
  - It appends the entry only when no element equals it exactly.
  - It keeps every other key and element.
  - It keeps the one error branch and writes the file only when it changed.
  - The report gains one `changed+=` line for the entry.
- **No `excludedCommands` entry** for `just update-plugin-dev` or
  `just dogfood`. The consumer's `justfile` is writable, so an excluded recipe
  could be rewritten by a sandboxed command and then run unsandboxed. Both
  recipes run at the `!` prompt or in the human's shell.
- **A migration note**, not marked breaking, tells existing consumers to re-run
  `install.sh` from their own shell or to add the entry by hand.
  `update-plugin-dev` does not re-run `install.sh`.

## Steps

1. Done: the probe, in `reports/probe.md`.
2. **Red** (Sonnet): `tests/install-sandbox-test.sh`, with the fixture from
   `tests/install-settings-test.sh`. Cases:
   - a fresh settings file;
   - a file with other `sandbox` keys and other `denyWrite` paths, which
     survive;
   - the entry already present, so the file stays byte-identical;
   - the report line.

   Then a red review by a different agent.
3. **Green** (Haiku): `install.sh`, and `tests/install-settings-test.sh` if its
   whole-file expectations change.
4. **Docs** (Sonnet):
   - the decision in `docs/references/distribution.md` "Single `install.sh`
     handles bootstrap and wire", with the rejected `.claude/hooks` copy and the
     rejected `excludedCommands` entry;
   - in `docs/references/dogfood.md`, beside the `pre-tool` guard: Claude Code's
     own sandbox refusal of the loaded copy, with the probe's version;
   - the hub lines in `docs/design.md`;
   - the `!` instruction for `update-plugin-dev` in both READMEs, which
     `doc-sync-test.sh` checks;
   - the sandbox reason in `toolkit/manual/dogfood.md`'s human-shell rule;
   - the migration note.
5. **`just precommit`, one commit, `/code-review medium`** via `edify:review`.
   Once a dist tag ships it, a note in `~/code/edify/inbox/` naming the tag.
