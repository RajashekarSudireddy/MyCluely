# Architecture documentation

Document implemented behavior, starting from actual runtime entrypoints and tracing execution across major module, state, and I/O boundaries. Never infer architectural guarantees from directory names alone.

## Questions to answer

Include only the sections relevant to the repository's actual shape (application, service, CLI, library, monorepo, or data/research pipeline):

- **System identity & entrypoint:** What does the system do, what frameworks/runtimes does it depend on, and where does execution start?
- **Subsystem ownership:** Which modules own presentation, domain state, concurrency/lifecycle, external integrations, audio/media/compute pipelines, and persistence?
- **Data & control flow:** How do requests, events, or streams move across boundaries, and which direction do dependencies point?
- **Concurrency, state & failure contracts:** Which state machines, generation/epoch tokens, locks, actor boundaries, retries, or fallback chains keep changes safe?
- **Persistence & compatibility obligations:** What is stored on disk, in databases, Keychain, or preferences vs. kept in memory, and which identifiers, wire schemas, or public APIs carry backward-compatibility constraints?
- **Build, packaging & generated artifacts:** How are artifacts compiled, staged, signed, or bundled, and which directories are ephemeral caches vs. source of truth?
- **Verification & unverified surface:** Which automated test suites cover which architectural boundaries, and which behaviors still require manual, hardware, or live-credential verification?

## Presentation

- Provide a concise **source map** using repo-relative Markdown links (`[src/index.ts](src/index.ts)`).
- Add a compact **Mermaid diagram** (`flowchart TD`, `flowchart LR`, or `sequenceDiagram`) when data or lifecycle crosses nontrivial boundaries. Quote node labels containing parentheses or punctuation (`ID["Module (Role)"]`), avoid HTML tags inside labels, and verify every edge against source.
- Separate implemented behavior from planned migrations, optional extensions, or known gaps; label inferred rationale explicitly as an inference when no ADR or comment states the reason.
- Link to runbooks, API specs, migration logs, or security audits rather than copying their tables verbatim.

## Refresh vs. create

When `ARCHITECTURE.md` already exists, audit every claim, diagram edge, file path, protocol detail, and constant against current source. Replace outdated architecture narratives or stale template sections while preserving accurate design rationale.

## Completion

An incoming engineer or agent can locate the runtime entrypoint, trace end-to-end execution, identify the owning module for any change, check persistence/compatibility constraints, and distinguish automated test coverage from unverified boundaries—with every claim verified against source.
