The dogfood hooks (pre-tool, session-start) now read the plugin directory from
the root justfile with `just --dump --dump-format json`, accepting only a string
literal; two commits landed (drop the .envrc route, then the justfile read)
after an earlier fix commit for the same bug. The per-commit review of the last
two fix commits has not run. First action: dispatch one background
`/code-review medium` over `5484200` and `b068dfe` per edify:review (load
edify:dispatch first), then triage its findings.
