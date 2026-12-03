## Current task

Toolkit 0.19.0 gives a plugin with a dist.include a build step, and the handoff
plugin's Codex port was waiting for its dist tag, dist-v0.19.0. What is left
here is to tell that repository what adopting it takes. Its `sync-checkpoint`
recipe cannot become `build` unchanged: it finds its targets by globbing the
committed copies, which adoption removes, and the plugin's `dist.include` does
not list `agent-plugin`.

First action: check both claims against the handoff repository as it stands,
read-only, then propose to my human partner the text of a note for its `inbox/`,
and write it there only once they agree.
