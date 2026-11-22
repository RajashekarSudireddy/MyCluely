# Persistent project handoff

Write a dated, replaceable snapshot in root `HANDOFF.md` (or the repository's established handoff path) answering "where does the next developer or agent resume?" across any model or coding harness.

## Capture the current state

Include only the sections backed by current facts; omit empty categories rather than inventing blockers or backlogs:

- **Checkout & objective:** current branch/revision (when using Git), active task goal, and status.
- **Completed changes:** concise summary of changes another agent must account for, linked via repo-relative paths (`[src/auth.ts](src/auth.ts)`) rather than pasted diffs.
- **Verification evidence:** exact commands executed, outcomes, and artifact/log locations. Distinguish checks run on the current tree from historical reports or user-reported results, and note if subsequent edits postdate the last test run.
- **Remaining work / next steps:** ordered, actionable next steps with clear completion conditions, separating required tasks, verification gaps, and optional recommendations.
- **Operational notes:** relevant temporary paths, environment prerequisites, or cleanup steps.

## Freshness and boundaries

- Keep permanent working rules in `AGENTS.md` and system design in `ARCHITECTURE.md`; `HANDOFF.md` is a replaceable state snapshot, not an append-only chat log or new policy source.
- Exclude secrets, API keys, user-home absolute paths, and personal identifiers.

## Completion

A fresh agent on any model or harness can read `HANDOFF.md` and immediately know what changed, what verification is trustworthy, what remains unverified, and the exact next step to take.
