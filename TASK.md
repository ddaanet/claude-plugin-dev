## Current task

The 14 sibling consumers under /Users/david/code are on toolkit dist-v0.20.0
with the 0.18.0 denyWrite entry committed in each. dev now carries a reviewed
install.sh fix (5542c15..1ff03a5): a re-run prints a commit step naming only the
files it wrote plus a pointer to plugin-dev/README.md, the first-install steps
print only on the run that vendors, and the preflight refuses a missing jq or a
non-object settings.json before vendoring. That fix reaches consumers only
through a toolkit release. First action: offer my human partner the release of
dev with edify:release, as a patch.
