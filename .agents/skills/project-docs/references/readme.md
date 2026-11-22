# README documentation

Write `README.md` as the repository's human and onboarding front door. Ground every capability, requirement, and command in implemented source and manifests, and link to `ARCHITECTURE.md` and `AGENTS.md` instead of duplicating deep internals or agent-only guardrails.

## Establish what belongs here

Include only the sections the project warrants, scaled to its size:

- **Title and summary:** what the project does, target platform or runtime, and key technical characteristics in one short opening block.
- **Capabilities:** concrete implemented features rather than aspirational roadmap items (keep planned features clearly labeled if the project tracks them in `README.md`).
- **Requirements:** OS, toolchain/runtime versions, system dependencies, and required environment variable or credential names (never sample secret literals).
- **Quick start:** minimal, verified command sequence from fresh checkout to build, check, and run.
- **Usage and configuration:** core workflows, CLI flags, UI controls/shortcuts, or package entrypoints.
- **Development and verification:** test, lint, typecheck, preview, and clean commands matching `package.json`, `Makefile`, `Scripts/`, `Cargo.toml`, `pyproject.toml`, or CI configs.
- **Repository structure and documentation map:** concise top-level directory overview (noting gitignored build/cache outputs when local artifacts exist on disk), links to `[ARCHITECTURE.md](ARCHITECTURE.md)` and `[AGENTS.md](AGENTS.md)`, and license/third-party attributions.

## Refresh vs. create

When `README.md` already exists, preserve valid project identity, badges, screenshots, user workflows, and license declarations while updating stale commands, renamed folders, outdated model/dependency versions, and broken links. Retire boilerplate or generated template text that contradicts the codebase.

Keep all internal links repo-relative (`[ARCHITECTURE.md](ARCHITECTURE.md)`) and avoid user-home absolute filesystem paths, private emails, internal hostnames, or credential-shaped placeholders so repository secret scanners pass cleanly.

## Completion

A developer or agent reading `README.md` on a fresh checkout can identify prerequisites, build and verify the project, run its primary workflow, understand top-level directories, and navigate to `ARCHITECTURE.md`, `AGENTS.md`, and `LICENSE` with zero broken links.
