---
name: project-docs
description: Create or refresh repository AGENTS.md, ARCHITECTURE.md, README.md, CLAUDE.md pointer shims, and optional HANDOFF.md from actual code and work state. Use to bootstrap or sync project documentation, make a repository model- and agent-agnostic across coding agents, or record a persistent task-boundary handoff. Not for ordinary feature work or temporary chat summaries.
---

# Project Docs

Equip any developer, model, or coding agent (Claude Code, Codex, Antigravity, Cursor, Gemini CLI) to work reliably in a repository without the original chat. Derive every claim from the target repository's actual code, manifests, scripts, and work state rather than transplanting another project's stack or rules.

## Document roles and single source of truth

Keep each class of information in one authoritative file so updates remain single-place edits:

- **`README.md`:** human and onboarding entrypoint — project purpose, capabilities, prerequisites, quick start, development/verification commands, top-level directory map, and links to deeper docs.
- **`AGENTS.md`:** canonical vendor- and model-neutral agent contract — durable invariants, conditional context pointers, non-obvious conventions/traps, and validation gates.
- **`CLAUDE.md`:** thin cross-agent compatibility shim (`@AGENTS.md` plus a link to `[AGENTS.md](AGENTS.md)`) so tools that auto-load `CLAUDE.md` inherit `AGENTS.md` with zero rule drift.
- **`ARCHITECTURE.md`:** implemented system specification — runtime entrypoints, module ownership, interfaces, data/state flow, persistence/compatibility obligations, and verified vs. unverified boundaries.
- **`HANDOFF.md` *(optional / task-boundary)*:** replaceable dated snapshot of active branch, objective, completed changes, verification evidence, and ordered next steps.

## 1. Select scope and operation

| Operation | Scope & Behavior |
| --- | --- |
| `bootstrap` / `sync` (default) | Create missing files and refresh existing ones across the core agent-agnostic suite (`AGENTS.md`, `ARCHITECTURE.md`, `README.md`, and `CLAUDE.md` shim), plus `HANDOFF.md` when requested, already present, or needed to capture active work state. |
| Narrow file request | Touch only the explicitly requested file(s) (for example, `AGENTS.md, ARCHITECTURE.md, README.md`), creating any missing target and refreshing any existing target in place. |
| `handoff` | Create or refresh `HANDOFF.md` at a task boundary while leaving permanent docs unchanged unless linking or updates are requested. |

Honor explicit user file-scope or filename-casing preferences first; otherwise use uppercase root filenames (`AGENTS.md`, `ARCHITECTURE.md`, `README.md`, `CLAUDE.md`, `HANDOFF.md`) and preserve established documentation paths.

**Completion criterion:** Target file list and create-vs-refresh action for every file are determined before deep source reading begins.

## 2. Ground in the repository

Inspect root layout, build/package manifests (`package.json`, `Package.swift`, `pyproject.toml`, `Cargo.toml`, `go.mod`, `Makefile`, `Scripts/`), CI workflows, `.gitignore`, existing docs and agent configs (`README*`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `.cursorrules`, `ARCHITECTURE.md`, `HANDOFF.md`, `docs/`), representative runtime entrypoints, persistence boundaries, and test suites. Check Git branch/status when available; support non-Git workspaces cleanly.

- **Empty or moved workspace:** If the workspace has no source files yet or a consequential scope decision is missing, ask concise clarifying questions rather than inventing a stack or architecture.
- **Consolidate agent rules:** When `CLAUDE.md`, `GEMINI.md`, or other tool-specific files carry unique project rules, merge those durable rules into `AGENTS.md` before turning shims into thin pointers. Preserve human-authored policies unless revision was requested.
- **Scale to the project:** Match length to complexity—a small CLI or library warrants compact sections; a multi-subsystem app or monorepo warrants a root map and conditional pointers into subsystem docs.

**Completion criterion:** Every command, file path, entrypoint, and architectural claim maps to an observed repository file or explicit user decision.

## 3. Author or refresh only in-scope files

Load only the reference guides matching your target files:

- Creating or refreshing `AGENTS.md` or `CLAUDE.md` shim: read [references/agents.md](references/agents.md).
- Creating or refreshing `ARCHITECTURE.md`: read [references/architecture.md](references/architecture.md).
- Creating or refreshing `README.md`: read [references/readme.md](references/readme.md).
- Creating or refreshing `HANDOFF.md`: read [references/handoff.md](references/handoff.md).

Keep all generated documentation **model- and harness-agnostic**: express rules through portable repository facts (commands, file paths, module boundaries, state invariants) rather than single-model prompt phrasing or vendor-only slash commands.

Respect current authorization: a documentation task authorizes documentation edits only—leave builds, dependency installs, live services, commits, and deployments untouched unless needed to establish a material fact or requested by the user. Exclude secrets, API keys, user-home absolute paths, private emails, and internal hostnames; use repo-relative Markdown links (`[ARCHITECTURE.md](ARCHITECTURE.md)`).

## 4. Verify and report

Before finishing, verify every modified or created file:

1. Every repo-relative Markdown link resolves to an existing file or directory on disk.
2. Every build, test, lint, run, and clean command matches current manifests, scripts, or CI workflows.
3. `CLAUDE.md` (when in scope) imports `@AGENTS.md` cleanly without duplicating policy text.
4. Generated/gitignored caches and build outputs are distinguished from tracked source, and zero scaffold placeholders (`TODO`, `<project>`) or secret-scanner triggers remain.

Finish with clickable links to created/updated files, a one-line summary of each file's role, the verification checks performed, and any unverified runtime boundaries.
