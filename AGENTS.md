# Photo Collage

## Agent skills

### Issue tracker

Issues live in GitHub Issues on dfujiwara/photo-collage, managed with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Default vocabulary: needs-triage, needs-info, ready-for-agent, ready-for-human, wontfix. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.

### Architecture

How the tools, hand-off files and cross-cutting rules fit together: `docs/ARCHITECTURE.md`. Read it before changing a tool's boundary or a file passed between steps.

### Verification

How changes are checked, what needs a human run, and the definition of done: `docs/VERIFICATION.md`. Read it before finishing a change or opening a PR.
