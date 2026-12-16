# Writing guide for this blueprint

The blueprint describes how to build an **AI software factory**: a pipeline that takes a
structured ticket, lets a coding agent implement it in a sandbox, verifies the change with
deterministic checks and an AI review, and delivers it as a pull/merge request that people
review and merge. It is derived from one real factory (see `case-study/`) but written so
any team can apply it to its own project.

## Rules

- Generic first: no internal host names, user IDs, ticket keys, tokens, product or company
  names. The case study is anonymised ("an Android platform configuration service split over three
  repositories", "the build host").
- Tool-neutral: describe concepts; name tools only as examples (GitHub Actions, GitLab CI,
  a local or VM loop; OpenCode, Claude Code, Codex as agent runtimes, OpenCode as reference).
- Covered variants: runners GitHub Actions, GitLab CI, local machine or VM loop. Git flows:
  PR/MR review flow; changes that span several repositories. Test setups: unit and
  integration tests, long builds (big monorepos, OS images), emulator or device tests,
  web/UI end-to-end tests.
- Tone: positive and practical. Problems are framed as lessons and design rules
  ("we learned to …", "design rule: …"), not incident stories.
- Lean: short sections, concrete checklists, decisions with their trade-offs. No filler.
  Each doc starts with a 2–3 sentence summary and ends with a short checklist.
- Markdown, English, sentence-case headings, relative links between docs.
- Do not copy text from the source factory verbatim; generalise.

## Glossary (use these terms consistently)

| Term | Meaning |
|---|---|
| factory | The whole system: intake, runner, agent, gates, review, delivery, records |
| ticket | The work request in the issue tracker |
| spec | The structured, machine-readable part of a ticket the factory works from |
| run | One end-to-end execution of the factory for one ticket |
| stage | One step of a run (intake, prepare, implement, build, verify, review, deliver, report) |
| runner | Where a run executes (CI runner, VM, local machine) |
| workspace | The checked-out repositories plus scratch area the agent works in |
| agent | The coding agent session that edits the code |
| reviewer | The separate, read-only AI review session |
| gate | A deterministic check that must pass (build, tests, format, lint, hygiene) |
| fix round | Sending a gate or review failure back to the agent for another attempt |
| delivery | Pushing branches and opening PR/MRs; never merging |
| rework | A run that updates an open PR/MR from its review comments |
| result file | The agent's structured report (status, summary, assumptions, verification) |
| run record | What the factory stores per run (spec used, stages, cost, outcome, failure category) |
| failure category | agent, product (already broken on main), infra, input (spec/ticket) |
| eval | A practice task replayed from history with hidden tests, to measure quality |
| launch | Starting a run (manual, dashboard, periodic job) |

## File ownership (one author each; link, don't duplicate)

| File | Topic |
|---|---|
| `README.md` | Overview, reading order, how to use the blueprint (written last, by the editor) |
| `docs/01-concept.md` | What a factory is, why, principles, what it is not |
| `docs/02-architecture.md` | Components and data flow, stage model, state and records |
| `docs/03-runners.md` | GitHub Actions, GitLab CI, local/VM loop; sandboxing, secrets, single shared resources |
| `docs/04-git-flows.md` | Branching, PR/MR flow, multi-repo changes, rework and rebasing, never-merge |
| `docs/05-spec-and-intake.md` | Spec design, templates, intake validation, task types |
| `docs/06-agent-instructions.md` | Instruction design, layering, lean-output rules, result file |
| `docs/07-quality-gates.md` | Deterministic gates, test strategy per setup, fix rounds, long builds |
| `docs/08-ai-review.md` | Reviewer design, severity, bloat checks, review-fix loop |
| `docs/09-delivery-and-rework.md` | Delivery mechanics, MR text, review-comment rework |
| `docs/10-observability.md` | Run records, dashboard, metrics, failure categories, cost |
| `docs/11-evals.md` | Practice tasks with hidden tests, scoring, regular eval runs |
| `docs/12-operations.md` | Periodic jobs, upkeep, capacity, launching, access control |
| `docs/13-security.md` | Guardrails, permissions, secrets, threat model |
| `docs/14-build-up.md` | Building a factory in phases from zero |
| `docs/15-improvement-loop.md` | The repeatable improvement loop (measure, analyse, plan, implement in parallel, verify) |
| `templates/` | Spec template, agent instructions, reviewer prompt, result file schema, pipeline skeletons |
| `case-study/` | The anonymised real factory, mapped to the blueprint |
