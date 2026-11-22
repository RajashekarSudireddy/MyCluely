# Agent guidance and cross-agent shims

Write `AGENTS.md` for the next coding agent's decisions across any model or harness—not as a tour of every file in the repository. Because `AGENTS.md` sits in always-loaded context on every turn, keep universal rules compact and push branch-specific details behind conditional context pointers.

## Model- and agent-agnostic design

- **Vendor-neutral language:** Express instructions using concrete repository primitives—commands, file paths, module boundaries, schema rules, and checkable invariants. Avoid binding repository rules to one vendor's model identifiers, proprietary slash commands, or agent-specific tool names (except where AI models are part of the application's own runtime code).
- **Single policy home (`AGENTS.md`) + thin `CLAUDE.md` shim:** Keep all durable agent rules in root `AGENTS.md`. When `CLAUDE.md` is in scope, write or refresh it as a minimal pointer shim so Claude Code loads `AGENTS.md` natively while every `AGENTS.md`-aware agent reads the same source:
  ```markdown
  @AGENTS.md

  See [AGENTS.md](AGENTS.md) for repository working rules, architecture pointers, and verification commands.
  ```
- **Safe consolidation:** Before replacing an existing `CLAUDE.md`, `GEMINI.md`, or `.cursorrules` with a pointer shim, inspect its contents and merge any unique, valid project rules into `AGENTS.md` so zero human-authored safeguards are lost.

## Establish what belongs in `AGENTS.md`

Cache what a one-step environment lookup misses, and leave obvious lookups to manifests:

- **Verification & build gates:** Canonical check, build, test, lint, preview, and run commands derived from maintained scripts/manifests, plus required compiler/linter flags (such as warnings-as-errors or target OS) and test isolation rules.
- **Conditional context pointers:** Front-load the trigger condition for each linked doc ("When changing X, read `[ARCHITECTURE.md](ARCHITECTURE.md)`") instead of listing every file unconditionally.
- **Compact source map:** High-level directory ownership table when module boundaries are non-obvious.
- **Non-obvious invariants & traps:** Ownership boundaries, state/concurrency guards, UI frame or API compatibility budgets, generated files and their generators, credential/logging hygiene, and gitignored artifact rules.
- **Optional session handoff rule:** Include `HANDOFF.md` start/end instructions when the repository uses `HANDOFF.md` or the user requested handoff support.

Preserve existing nested `AGENTS.md` scopes when a subdirectory (such as a separate frontend or firmware package) has genuinely distinct rules; add nested files only when subsystem rules diverge meaningfully from root.

## Keep it authoritative and lean

- Preserve human-authored policies unless the user authorized revising them.
- Keep ephemeral state—dirty Git status, one-off bug notes, dated test counts, and temporary task progress—out of `AGENTS.md` (place current session state in `HANDOFF.md`).
- Prefer positive, checkable instructions ("Authenticate requests via the `x-goog-api-key` header"). Retain prohibitions when they guard concrete invariants, paired immediately with the supported action.

## Completion

Every rule in `AGENTS.md` alters default agent behavior or prevents a concrete repository trap, every command and relative link resolves against current source, and `CLAUDE.md` (when included) delegates cleanly to `AGENTS.md` with zero duplicated rules.
