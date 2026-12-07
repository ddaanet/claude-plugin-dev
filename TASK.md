## Current task

Release the toolkit as a minor version through `edify:release`: `dev` carries
`dist.validate-allow` (2582bfc, review fixes fd3f41e and 843b768), which lets a
plugin accept named `claude plugin validate --strict` warnings by path, so
gitlore can release again while shipping `bin/`. Those commits had only
per-commit medium reviews; the release's own steps (simplify, the Fable and
Codex release reviews over `main...dev`, triage, the medium loop) have not run.
No migration note: the file is opt-in. `toolkit/dist.sh` is 19971 of 20000
bytes, so a fix that grows it needs a split commit first. gitlore already has a
note in its inbox telling it to vendor the new dist tag and commit
`dist.validate-allow` listing `bin`. First action: invoke `edify:release` at
step 1.
